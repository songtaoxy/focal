import Foundation

/// Local directory / iCloud Drive file-bus implementation of `SyncTransportPort`.
/// Physically isolates `.git` / `.sqlite` and trips privacy circuit breaker on `#private` / `@local`.
public actor FileBusSyncTransport: SyncTransportPort {
    public static let mirrorDirectoryName = "mirror"

    public let busRootURL: URL
    public let spaceID: String
    public let deviceID: String
    public let manifestStore: ManifestWatermarkStore
    public let quarantineManager: QuarantineManager

    private let fileManager: FileManager
    private let mirrorURL: URL
    private let spoolURL: URL
    private let walURL: URL
    private let isoFormatter: ISO8601DateFormatter

    public init(busRootURL: URL, spaceID: String, deviceID: String) {
        self.busRootURL = busRootURL
        self.spaceID = spaceID
        self.deviceID = deviceID
        self.fileManager = .default
        self.mirrorURL = busRootURL.appendingPathComponent(Self.mirrorDirectoryName, isDirectory: true)
        self.spoolURL = busRootURL.appendingPathComponent(SpoolCodec.directoryName, isDirectory: true)
        self.walURL = busRootURL.appendingPathComponent(OpsWalCodec.directoryName, isDirectory: true)
        self.manifestStore = ManifestWatermarkStore(busRootURL: busRootURL, spaceID: spaceID, deviceID: deviceID)
        self.quarantineManager = QuarantineManager(busRootURL: busRootURL)
        self.isoFormatter = ISO8601DateFormatter()
    }

    public func ensureLayout() throws {
        try fileManager.createDirectory(at: mirrorURL, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: spoolURL, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: walURL, withIntermediateDirectories: true)
        try fileManager.createDirectory(
            at: busRootURL.appendingPathComponent(QuarantineManager.directoryName, isDirectory: true),
            withIntermediateDirectories: true
        )
    }

    public func publish(_ envelope: SyncEnvelope) async throws {
        if SpoolCodec.requiresIsolation(envelope) {
            throw SyncBusError.privacyCircuitBreakerTripped(envelope.anchorID)
        }
        guard let hlc = HLCTimestamp(canonicalString: envelope.hlcTimestamp) else {
            throw SyncBusError.invalidHLCTimestamp(envelope.hlcTimestamp)
        }
        try ensureLayout()

        let decodedOp = try? JSONDecoder().decode(WalOperation.self, from: envelope.payload)
        let record = SpoolEnvelopeRecord(
            spoolID: UUID().uuidString.lowercased(),
            deviceID: deviceID,
            anchorID: envelope.anchorID,
            hlc: hlc,
            createdAtISO8601: isoFormatter.string(from: Date()),
            envelope: envelope,
            operation: decodedOp
        )
        let encoded = try SpoolCodec.encode(record)
        let target = spoolURL.appendingPathComponent(SpoolCodec.fileName(for: record))
        try AtomicFileWriter.write(encoded, to: target, fileManager: fileManager)
        _ = try await manifestStore.recordWalWatermark(deviceID: deviceID, hlc: hlc)
    }

    public func publishOperation(_ operation: WalOperation) async throws {
        if SpoolCodec.requiresIsolation(operation) {
            throw SyncBusError.privacyCircuitBreakerTripped(operation.anchorID)
        }
        try ensureLayout()

        let line = try OpsWalCodec.encodeOperation(operation)
        let safeDevice = AtomicFileWriter.sanitizeFileComponent(deviceID)
        let walFile = walURL.appendingPathComponent("\(safeDevice).\(OpsWalCodec.fileExtension)")
        try AtomicFileWriter.appendLineAtomic(line, to: walFile, fileManager: fileManager)
        _ = try await manifestStore.recordWalWatermark(deviceID: deviceID, hlc: operation.hlc)
    }

    public func pullPending() async throws -> [SyncEnvelope] {
        try ensureLayout()
        let manifest = try await manifestStore.load()
        let consumed = Set(manifest.pendingSpoolIDs)

        let contents = try fileManager.contentsOfDirectory(
            at: spoolURL,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )
        let candidates = contents
            .filter { $0.lastPathComponent.hasSuffix(SpoolCodec.fileSuffix) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }

        var records: [SpoolEnvelopeRecord] = []
        for fileURL in candidates {
            let rawData: Data
            do {
                rawData = try Data(contentsOf: fileURL)
            } catch {
                _ = try await quarantineManager.quarantine(
                    fileURL: fileURL,
                    rawData: nil,
                    reason: "Read failure: \(error.localizedDescription)"
                )
                continue
            }

            do {
                let record = try SpoolCodec.decode(rawData, sourceName: fileURL.lastPathComponent)
                if consumed.contains(record.spoolID) { continue }
                if SpoolCodec.requiresIsolation(record.envelope) {
                    _ = try await quarantineManager.quarantine(
                        fileURL: fileURL,
                        rawData: rawData,
                        reason: "Privacy marker detected inside shared spool"
                    )
                    continue
                }
                records.append(record)
            } catch {
                _ = try await quarantineManager.quarantine(
                    fileURL: fileURL,
                    rawData: rawData,
                    reason: error.localizedDescription
                )
            }
        }

        return records
            .sorted { $0.hlc < $1.hlc }
            .map(\.envelope)
    }

    public func pullWalOperations() async throws -> [WalOperation] {
        try ensureLayout()
        let contents = try fileManager.contentsOfDirectory(
            at: walURL,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )
        let walFiles = contents
            .filter { $0.pathExtension == OpsWalCodec.fileExtension }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }

        var allOps: [WalOperation] = []
        for fileURL in walFiles {
            guard let data = try? Data(contentsOf: fileURL) else { continue }
            let result = OpsWalCodec.decodeJSONLLenient(data)
            allOps.append(contentsOf: FieldLevelCRDTMerger.filterSyncable(result.operations))
        }
        return allOps.sorted { $0.hlc < $1.hlc }
    }

    /// Mirrors a non-forbidden relative file into `mirror/` and updates manifest checksum.
    public func mirrorFile(relativePath: String, content: Data) async throws {
        let validPath = try AtomicFileWriter.validateRelativePath(relativePath)
        let lower = validPath.lowercased()
        if lower == ".git" || lower.hasPrefix(".git/") ||
           lower.hasSuffix(".sqlite") || lower.hasSuffix(".sqlite-wal") || lower.hasSuffix(".sqlite-shm") {
            throw SyncBusError.forbiddenMirrorEntry(validPath)
        }
        try ensureLayout()
        let target = mirrorURL.appendingPathComponent(validPath)
        try AtomicFileWriter.write(content, to: target, fileManager: fileManager)
        _ = try await manifestStore.recordMirrorChecksum(relativePath: validPath, data: content)
    }

    /// Mirrors a packed Path C JSON snapshot (`focal_pathc_snapshot.json`) instead of 10k bare `.md` files.
    public func mirrorPathCSnapshot(_ snapshot: PathCSyncSnapshot) async throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let payload = try encoder.encode(snapshot)
        try await mirrorFile(relativePath: PathCSyncSnapshot.defaultFileName, content: payload)
    }

    /// Reads the latest packed Path C JSON snapshot from `mirror/`, if present.
    public func loadPathCSnapshot() throws -> PathCSyncSnapshot? {
        let target = mirrorURL.appendingPathComponent(PathCSyncSnapshot.defaultFileName)
        guard fileManager.fileExists(atPath: target.path) else { return nil }
        let data = try Data(contentsOf: target)
        return try JSONDecoder().decode(PathCSyncSnapshot.self, from: data)
    }
}
