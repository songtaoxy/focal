import Foundation

/// Field name addressed by an atomic HLC WAL mutation (`_ops_wal/`).
public enum WalFieldName: String, Sendable, Equatable, Hashable, Codable, CaseIterable {
    case status
    case title
    case priority
    case tags
    case due
    case scheduled
    case done
    case remind
    case est
    case act
    case rec
    case customColumn
    case notes
    case section
    case archived
    case parent
    case order
    case projectPath
    case body
    case archivedFrom
}

/// Compact field-level CRDT mutation stored in `_ops_wal/*.jsonl`.
public struct WalOperation: Sendable, Equatable, Hashable, Codable {
    public let opID: String
    public let anchorID: AnchorID
    public let field: WalFieldName
    public let columnKey: String?
    public let value: String?
    public let hlc: HLCTimestamp
    public let deviceID: String
    public let localOnly: Bool

    public init(
        opID: String,
        anchorID: AnchorID,
        field: WalFieldName,
        columnKey: String? = nil,
        value: String?,
        hlc: HLCTimestamp,
        deviceID: String,
        localOnly: Bool = false
    ) {
        self.opID = opID
        self.anchorID = anchorID
        self.field = field
        self.columnKey = columnKey
        self.value = value
        self.hlc = hlc
        self.deviceID = deviceID
        self.localOnly = localOnly
    }
}
