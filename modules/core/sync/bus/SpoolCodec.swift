import Foundation

/// Immutable envelope persisted inside `_inbox_spool/` for atomic cross-device delivery.
public struct SpoolEnvelopeRecord: Sendable, Equatable, Codable {
    public static let currentSchemaVersion = 1

    public let schemaVersion: Int
    public let spoolID: String
    public let deviceID: String
    public let anchorID: AnchorID
    public let hlc: HLCTimestamp
    public let createdAtISO8601: String
    public let envelope: SyncEnvelope
    public let operation: WalOperation?

    public init(
        schemaVersion: Int = Self.currentSchemaVersion,
        spoolID: String,
        deviceID: String,
        anchorID: AnchorID,
        hlc: HLCTimestamp,
        createdAtISO8601: String,
        envelope: SyncEnvelope,
        operation: WalOperation? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.spoolID = spoolID
        self.deviceID = deviceID
        self.anchorID = anchorID
        self.hlc = hlc
        self.createdAtISO8601 = createdAtISO8601
        self.envelope = envelope
        self.operation = operation
    }
}

/// Codec and privacy circuit-breaker classifier for `_inbox_spool/` envelopes.
public enum SpoolCodec {
    public static let directoryName = "_inbox_spool"
    public static let fileSuffix = ".spool.json"

    private static let decoder = JSONDecoder()
    private static let encoder: JSONEncoder = {
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        return enc
    }()

    /// Returns `true` when `text` contains a standalone `#private` or `@local` marker (case-insensitive).
    public static func containsPrivacyMarker(in text: String) -> Bool {
        let markers = InlineMeta.privacyMarkers
        var current = ""
        current.reserveCapacity(16)

        func flushAndCheck() -> Bool {
            defer { current.removeAll(keepingCapacity: true) }
            guard !current.isEmpty else { return false }
            return markers.contains(current.lowercased())
        }

        for scalar in text.unicodeScalars {
            let ch = Character(scalar)
            if ch.isLetter || ch.isNumber || ch == "_" || ch == "-" || ch == "#" || ch == "@" {
                current.unicodeScalars.append(scalar)
            } else if flushAndCheck() {
                return true
            }
        }
        return flushAndCheck()
    }

    /// Returns `true` when a WAL operation must stay strictly on the originating device.
    public static func requiresIsolation(_ operation: WalOperation) -> Bool {
        if operation.localOnly { return true }
        if let value = operation.value, containsPrivacyMarker(in: value) {
            return true
        }
        return false
    }

    /// Returns `true` when a sync envelope carries a `localOnly` op or privacy marker.
    public static func requiresIsolation(_ envelope: SyncEnvelope) -> Bool {
        if let decodedOp = try? decoder.decode(WalOperation.self, from: envelope.payload) {
            return requiresIsolation(decodedOp)
        }
        if let text = String(data: envelope.payload, encoding: .utf8),
           containsPrivacyMarker(in: text) {
            return true
        }
        return false
    }

    public static func fileName(for record: SpoolEnvelopeRecord) -> String {
        let hlcPart = AtomicFileWriter.sanitizeFileComponent(record.hlc.canonicalString)
        let devicePart = AtomicFileWriter.sanitizeFileComponent(record.deviceID)
        let idPart = AtomicFileWriter.sanitizeFileComponent(record.spoolID)
        return "\(hlcPart)-\(devicePart)-\(idPart)\(fileSuffix)"
    }

    public static func encode(_ record: SpoolEnvelopeRecord) throws -> Data {
        if let op = record.operation, requiresIsolation(op) {
            throw SyncBusError.privacyCircuitBreakerTripped(record.anchorID)
        }
        if requiresIsolation(record.envelope) {
            throw SyncBusError.privacyCircuitBreakerTripped(record.anchorID)
        }
        do {
            return try encoder.encode(record)
        } catch {
            throw SyncBusError.ioFailure("Failed to encode spool record: \(error.localizedDescription)")
        }
    }

    public static func decode(_ data: Data, sourceName: String) throws -> SpoolEnvelopeRecord {
        let record: SpoolEnvelopeRecord
        do {
            record = try decoder.decode(SpoolEnvelopeRecord.self, from: data)
        } catch {
            throw SyncBusError.corruptedEnvelope(source: sourceName, reason: error.localizedDescription)
        }
        guard record.schemaVersion == SpoolEnvelopeRecord.currentSchemaVersion else {
            throw SyncBusError.corruptedEnvelope(
                source: sourceName,
                reason: "Unsupported schemaVersion \(record.schemaVersion)"
            )
        }
        guard !record.spoolID.isEmpty, !record.deviceID.isEmpty else {
            throw SyncBusError.corruptedEnvelope(source: sourceName, reason: "Empty spoolID or deviceID")
        }
        guard record.envelope.anchorID == record.anchorID else {
            throw SyncBusError.corruptedEnvelope(source: sourceName, reason: "Mismatched anchorID")
        }
        guard record.envelope.hlcTimestamp == record.hlc.canonicalString else {
            throw SyncBusError.corruptedEnvelope(source: sourceName, reason: "Mismatched hlcTimestamp")
        }
        return record
    }
}
