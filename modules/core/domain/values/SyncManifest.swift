import Foundation

/// Snapshot manifest written atomically to `.focal_sync_manifest.json`.
public struct SyncManifest: Sendable, Equatable, Codable {
    public static let currentSchemaVersion = 1

    public let schemaVersion: Int
    public let spaceID: String
    public let deviceID: String
    public let lastHLC: String
    public let mirrorChecksums: [String: String]
    public let walWatermarks: [String: String]
    public let pendingSpoolIDs: [String]
    public let updatedAtISO8601: String

    public init(
        schemaVersion: Int = Self.currentSchemaVersion,
        spaceID: String,
        deviceID: String,
        lastHLC: String,
        mirrorChecksums: [String: String] = [:],
        walWatermarks: [String: String] = [:],
        pendingSpoolIDs: [String] = [],
        updatedAtISO8601: String
    ) {
        self.schemaVersion = schemaVersion
        self.spaceID = spaceID
        self.deviceID = deviceID
        self.lastHLC = lastHLC
        self.mirrorChecksums = mirrorChecksums
        self.walWatermarks = walWatermarks
        self.pendingSpoolIDs = pendingSpoolIDs
        self.updatedAtISO8601 = updatedAtISO8601
    }
}
