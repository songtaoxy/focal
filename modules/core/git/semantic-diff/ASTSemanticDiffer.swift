import Foundation

/// Computes anchor-indexed semantic task diffs between Markdown documents or Git commits.
public struct ASTSemanticDiffer: Sendable {
    public let runner: GitProcessRunner
    private let codec: any CodecPort

    public init(runner: GitProcessRunner, codec: any CodecPort = FocalCodec()) {
        self.runner = runner
        self.codec = codec
    }

    /// Pure in-memory semantic diff between two UTF-8 Markdown document snapshots.
    public func diffDocuments(
        projectPath: String,
        fromUTF8: Data?,
        toUTF8: Data?
    ) throws -> [SemanticTaskChange] {
        let beforeMap = try indexTasks(utf8: fromUTF8, projectPath: projectPath)
        let afterMap = try indexTasks(utf8: toUTF8, projectPath: projectPath)

        var changes: [SemanticTaskChange] = []
        let allAnchors = Set(beforeMap.keys).union(afterMap.keys).sorted { $0.rawValue < $1.rawValue }
        for anchor in allAnchors {
            switch (beforeMap[anchor], afterMap[anchor]) {
            case (nil, let after?):
                changes.append(TaskChangeSummaryBuilder.makeAdded(projectPath: projectPath, after: after))
            case (let before?, nil):
                changes.append(TaskChangeSummaryBuilder.makeRemoved(projectPath: projectPath, before: before))
            case (let before?, let after?):
                if let modified = TaskChangeSummaryBuilder.makeModified(
                    projectPath: projectPath,
                    before: before,
                    after: after
                ) {
                    changes.append(modified)
                }
            case (nil, nil):
                continue
            }
        }
        return changes
    }

    /// Computes semantic task changes across all modified Markdown files between two commits.
    public func diffCommits(fromCommit: String, toCommit: String) async throws -> [SemanticTaskChange] {
        let validFrom = try GitProcessRunner.validateCommitish(fromCommit)
        let validTo = try GitProcessRunner.validateCommitish(toCommit)

        let changedFilesRes = try await runner.run([
            "diff", "--name-only", "-z", validFrom, validTo, "--", "*.md",
        ])
        let paths = changedFilesRes.stdout
            .split(separator: 0)
            .compactMap { String(bytes: $0, encoding: .utf8) }
            .filter { !$0.isEmpty }
            .sorted()

        var allChanges: [SemanticTaskChange] = []
        for relativePath in paths {
            let validPath = try GitProcessRunner.validateRelativePath(relativePath)
            let beforeData = try await readBlob(commit: validFrom, relativePath: validPath)
            let afterData = try await readBlob(commit: validTo, relativePath: validPath)
            let fileChanges = try diffDocuments(
                projectPath: validPath,
                fromUTF8: beforeData,
                toUTF8: afterData
            )
            allChanges.append(contentsOf: fileChanges)
        }
        return allChanges
    }

    private func readBlob(commit: String, relativePath: String) async throws -> Data? {
        let res = try await runner.run(["show", "\(commit):\(relativePath)"], allowFailure: true)
        guard res.exitCode == 0 else { return nil }
        return res.stdout
    }

    private func indexTasks(utf8: Data?, projectPath: String) throws -> [AnchorID: TaskNode] {
        guard let utf8, !utf8.isEmpty else { return [:] }
        let doc = try codec.parseDocument(utf8: utf8, projectPath: projectPath)
        var map: [AnchorID: TaskNode] = [:]
        map.reserveCapacity(doc.tasks.count)
        for task in doc.tasks {
            map[task.anchorID] = task
        }
        return map
    }
}
