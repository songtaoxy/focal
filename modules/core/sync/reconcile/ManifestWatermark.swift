import CryptoKit
import Foundation

/// Persists and advances `.focal_sync_manifest.json` watermarks atomically.
public actor ManifestWatermarkStore {
    public static let fileName = ".focal_sync_manifest.json"

    public let busRootURL: URL
    public let spaceID: String
    public let deviceID: String
    public let manifestURL: URL

    private let fileManager: FileManager
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder
    private let isoFormatter: ISO8601DateFormatter

    public init(busRootURL: URL, spaceID: String, deviceID: String) {
        self.busRootURL = busRootURL
        self.spaceID = spaceID
        self.deviceID = deviceID
        self.manifestURL = busRootURL.appendingPathComponent(Self.fileName)
        self.fileManager = .default
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys, .prettyPrinted]
        self.encoder = enc
        self.decoder = JSONDecoder()
        self.isoFormatter = ISO8601DateFormatter()
    }

    public func load() throws -> SyncManifest {
        guard fileManager.fileExists(atPath: manifestURL.path) else {
            return SyncManifest(
                spaceID: spaceID,
                deviceID: deviceID,
                lastHLC: HLCTimestamp(physicalMs: 0, logical: 0, nodeID: deviceID).canonicalString,
                updatedAtISO8601: isoFormatter.string(from: Date())
            )
        }
        let data = try Data(contentsOf: manifestURL)
        let manifest: SyncManifest
        do {
            manifest = try decoder.decode(SyncManifest.self, from: data)
        } catch {
            throw SyncBusError.invalidManifest(reason: error.localizedDescription)
        }
        guard manifest.schemaVersion == SyncManifest.currentSchemaVersion else {
            throw SyncBusError.invalidManifest(reason: "Unsupported schemaVersion \(manifest.schemaVersion)")
        }
        return manifest
    }

    public func save(_ manifest: SyncManifest) throws {
        let data = try encoder.encode(manifest)
        try AtomicFileWriter.write(data, to: manifestURL, fileManager: fileManager)
    }

    /// Monotonically advances the per-device WAL watermark and global `lastHLC`.
    public func recordWalWatermark(deviceID: String, hlc: HLCTimestamp) throws -> SyncManifest {
        let current = try load()
        var watermarks = current.walWatermarks
        if let prevRaw = watermarks[deviceID], let prev = HLCTimestamp(canonicalString: prevRaw), prev >= hlc {
            // Keep existing higher watermark.
        } else {
            watermarks[deviceID] = hlc.canonicalString
        }
        let nextLastHLC = maxHLCString(current.lastHLC, hlc)
        let updated = SyncManifest(
            schemaVersion: SyncManifest.currentSchemaVersion,
            spaceID: current.spaceID,
            deviceID: current.deviceID,
            lastHLC: nextLastHLC,
            mirrorChecksums: current.mirrorChecksums,
            walWatermarks: watermarks,
            pendingSpoolIDs: current.pendingSpoolIDs,
            updatedAtISO8601: isoFormatter.string(from: Date())
        )
        try save(updated)
        return updated
    }

    public func recordMirrorChecksum(relativePath: String, data: Data) throws -> SyncManifest {
        let current = try load()
        var checksums = current.mirrorChecksums
        checksums[relativePath] = Self.sha256Hex(data)
        let updated = SyncManifest(
            schemaVersion: SyncManifest.currentSchemaVersion,
            spaceID: current.spaceID,
            deviceID: current.deviceID,
            lastHLC: current.lastHLC,
            mirrorChecksums: checksums,
            walWatermarks: current.walWatermarks,
            pendingSpoolIDs: current.pendingSpoolIDs,
            updatedAtISO8601: isoFormatter.string(from: Date())
        )
        try save(updated)
        return updated
    }

    public func recordProcessedSpoolIDs(_ ids: [String], lastHLC: HLCTimestamp? = nil) throws -> SyncManifest {
        let current = try load()
        let merged = Array(Set(current.pendingSpoolIDs).union(ids)).sorted()
        let nextHLC = lastHLC.map { maxHLCString(current.lastHLC, $0) } ?? current.lastHLC
        let updated = SyncManifest(
            schemaVersion: SyncManifest.currentSchemaVersion,
            spaceID: current.spaceID,
            deviceID: current.deviceID,
            lastHLC: nextHLC,
            mirrorChecksums: current.mirrorChecksums,
            walWatermarks: current.walWatermarks,
            pendingSpoolIDs: merged,
            updatedAtISO8601: isoFormatter.string(from: Date())
        )
        try save(updated)
        return updated
    }

    public static func sha256Hex(_ data: Data) -> String {
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private func maxHLCString(_ existingRaw: String, _ incoming: HLCTimestamp) -> String {
        if let existing = HLCTimestamp(canonicalString: existingRaw), existing >= incoming {
            return existing.canonicalString
        }
        return incoming.canonicalString
    }
}
