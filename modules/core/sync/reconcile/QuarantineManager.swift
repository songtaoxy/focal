import Foundation

/// Audit record persisted next to every quarantined spool envelope.
public struct QuarantinedItem: Sendable, Equatable, Codable {
    public let originalName: String
    public let quarantinedName: String
    public let reason: String
    public let quarantinedAtISO8601: String

    public init(
        originalName: String,
        quarantinedName: String,
        reason: String,
        quarantinedAtISO8601: String
    ) {
        self.originalName = originalName
        self.quarantinedName = quarantinedName
        self.reason = reason
        self.quarantinedAtISO8601 = quarantinedAtISO8601
    }
}

/// Moves malformed or policy-violating sync envelopes out of `_inbox_spool/` into `_quarantine/`.
public actor QuarantineManager {
    public static let directoryName = "_quarantine"
    private static let reasonSuffix = ".reason.json"

    public let quarantineURL: URL
    private let fileManager: FileManager
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder
    private let isoFormatter: ISO8601DateFormatter

    public init(busRootURL: URL) {
        self.quarantineURL = busRootURL.appendingPathComponent(Self.directoryName, isDirectory: true)
        self.fileManager = .default
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys, .prettyPrinted]
        self.encoder = enc
        self.decoder = JSONDecoder()
        self.isoFormatter = ISO8601DateFormatter()
    }

    public func quarantine(fileURL: URL, rawData: Data?, reason: String) throws -> QuarantinedItem {
        try fileManager.createDirectory(at: quarantineURL, withIntermediateDirectories: true)
        let originalName = fileURL.lastPathComponent
        let prefix = UUID().uuidString.lowercased().prefix(8)
        let quarantinedName = "\(prefix)-\(AtomicFileWriter.sanitizeFileComponent(originalName))"

        let payload = rawData ?? (try? Data(contentsOf: fileURL)) ?? Data()
        let destPayloadURL = quarantineURL.appendingPathComponent(quarantinedName)
        try AtomicFileWriter.write(payload, to: destPayloadURL, fileManager: fileManager)

        let item = QuarantinedItem(
            originalName: originalName,
            quarantinedName: quarantinedName,
            reason: reason,
            quarantinedAtISO8601: isoFormatter.string(from: Date())
        )
        let reasonURL = quarantineURL.appendingPathComponent("\(quarantinedName)\(Self.reasonSuffix)")
        try AtomicFileWriter.write(try encoder.encode(item), to: reasonURL, fileManager: fileManager)

        if fileManager.fileExists(atPath: fileURL.path) {
            try? fileManager.removeItem(at: fileURL)
        }
        return item
    }

    public func listQuarantined() throws -> [QuarantinedItem] {
        guard fileManager.fileExists(atPath: quarantineURL.path) else { return [] }
        let entries = try fileManager.contentsOfDirectory(
            at: quarantineURL,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )
        return entries
            .filter { $0.lastPathComponent.hasSuffix(Self.reasonSuffix) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .compactMap { url in
                guard let data = try? Data(contentsOf: url) else { return nil }
                return try? decoder.decode(QuarantinedItem.self, from: data)
            }
    }
}
