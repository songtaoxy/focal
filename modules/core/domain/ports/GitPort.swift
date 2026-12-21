import Foundation

/// Kind of semantic task change between two repository states.
public enum SemanticChangeKind: String, Sendable, Equatable, Hashable, Codable {
    case added
    case modified
    case removed
}

/// Anchor-indexed semantic change summary for Git audit drawer.
public struct SemanticTaskChange: Sendable, Equatable, Hashable, Codable {
    public let anchorID: AnchorID
    public let projectPath: String
    public let kind: SemanticChangeKind
    public let changedFields: [WalFieldName]
    public let beforeSummary: String?
    public let afterSummary: String?

    public init(
        anchorID: AnchorID,
        projectPath: String,
        kind: SemanticChangeKind,
        changedFields: [WalFieldName] = [],
        beforeSummary: String? = nil,
        afterSummary: String? = nil
    ) {
        self.anchorID = anchorID
        self.projectPath = projectPath
        self.kind = kind
        self.changedFields = changedFields
        self.beforeSummary = beforeSummary
        self.afterSummary = afterSummary
    }
}

/// Lightweight pointer to a safety ref under `refs/focal-snapshots/*`.
public struct GitSnapshotRef: Sendable, Equatable, Hashable, Codable {
    public let name: String
    public let commitHash: String

    public init(name: String, commitHash: String) {
        self.name = name
        self.commitHash = commitHash
    }
}

/// Contract for controlled local Git operations & semantic diffs (`modules/core/git/`).
public protocol GitPort: Sendable {
    func createSnapshotRef(label: String) async throws -> GitSnapshotRef
    func listSnapshotRefs() async throws -> [GitSnapshotRef]
    func semanticDiff(fromCommit: String, toCommit: String) async throws -> [SemanticTaskChange]
    func revertTask(anchorID: AnchorID, inFile relativePath: String, toCommit: String) async throws
}
