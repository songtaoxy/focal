import Foundation

/// Manages lightweight safety snapshot references under `refs/focal-snapshots/*`.
public struct SnapshotRefManager: Sendable {
    public static let refPrefix = "refs/focal-snapshots/"

    public let runner: GitProcessRunner

    public init(runner: GitProcessRunner) {
        self.runner = runner
    }

    public func createSnapshotRef(label: String, commit: String = "HEAD") async throws -> GitSnapshotRef {
        let validLabel = try GitProcessRunner.validateRefSegment(label)
        let validCommit = try GitProcessRunner.validateCommitish(commit)
        let refName = "\(Self.refPrefix)\(validLabel)"

        let resolved = try await runner.run([
            "rev-parse", "--verify", "--end-of-options", "\(validCommit)^{commit}",
        ])
        let commitHash = resolved.stdoutString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !commitHash.isEmpty else {
            throw GitError.invalidCommitish(validCommit)
        }

        try await runner.run(["update-ref", refName, commitHash])
        return GitSnapshotRef(name: refName, commitHash: commitHash)
    }

    public func listSnapshotRefs() async throws -> [GitSnapshotRef] {
        let result = try await runner.run([
            "for-each-ref",
            "--format=%(refname)%09%(objectname)",
            Self.refPrefix,
        ])
        return result.stdoutString
            .split(separator: "\n", omittingEmptySubsequences: true)
            .compactMap { line -> GitSnapshotRef? in
                let parts = line.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
                guard parts.count == 2 else { return nil }
                return GitSnapshotRef(name: String(parts[0]), commitHash: String(parts[1]))
            }
            .sorted { $0.name < $1.name }
    }

    /// Resets the repository working tree and HEAD to the specified snapshot reference.
    public func rollback(toRef refName: String) async throws {
        guard refName.hasPrefix(Self.refPrefix) else {
            throw GitError.invalidRefName(refName)
        }
        let label = String(refName.dropFirst(Self.refPrefix.count))
        _ = try GitProcessRunner.validateRefSegment(label)
        let validRef = try GitProcessRunner.validateCommitish(refName)

        let resolved = try await runner.run([
            "rev-parse", "--verify", "--end-of-options", "\(validRef)^{commit}",
        ])
        let commitHash = resolved.stdoutString.trimmingCharacters(in: .whitespacesAndNewlines)
        try await runner.run(["reset", "--hard", commitHash])
    }

    public func deleteSnapshotRef(label: String) async throws {
        let validLabel = try GitProcessRunner.validateRefSegment(label)
        let refName = "\(Self.refPrefix)\(validLabel)"
        try await runner.run(["update-ref", "-d", refName])
    }
}
