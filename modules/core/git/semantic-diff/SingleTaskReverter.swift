import Foundation

/// Restores a single task line identified by `AnchorID` to its historical commit bytes
/// with zero diff on every unrelated line.
public struct SingleTaskReverter: Sendable {
    public let runner: GitProcessRunner

    public init(runner: GitProcessRunner) {
        self.runner = runner
    }

    public func revertTask(anchorID: AnchorID, inFile relativePath: String, toCommit: String) async throws {
        let validPath = try GitProcessRunner.validateRelativePath(relativePath)
        let validCommit = try GitProcessRunner.validateCommitish(toCommit)

        let historicalRes = try await runner.run(["show", "\(validCommit):\(validPath)"])
        guard let historicalRange = Self.findTaskLineRange(anchorID: anchorID, in: historicalRes.stdout) else {
            throw GitError.anchorNotFound(anchorID, "\(validCommit):\(validPath)")
        }
        let historicalContent = historicalRes.stdout.subdata(in: historicalRange.contentRange)

        let targetURL = runner.repoURL.appendingPathComponent(validPath)
        let currentData: Data
        do {
            currentData = try Data(contentsOf: targetURL)
        } catch {
            throw GitError.ioFailure(error.localizedDescription)
        }
        guard let currentRange = Self.findTaskLineRange(anchorID: anchorID, in: currentData) else {
            throw GitError.anchorNotFound(anchorID, validPath)
        }

        var updated = Data()
        updated.reserveCapacity(currentData.count - currentRange.contentRange.count + historicalContent.count)
        updated.append(currentData.subdata(in: 0..<currentRange.contentRange.lowerBound))
        updated.append(historicalContent)
        updated.append(currentData.subdata(in: currentRange.contentRange.upperBound..<currentData.count))

        try Self.writeAtomically(updated, to: targetURL)
    }

    private struct LineByteRange {
        let contentRange: Range<Int>
    }

    /// Finds the exact UTF-8 byte span of the line ending in `^<anchorID>` (excluding CRLF/LF).
    private static func findTaskLineRange(anchorID: AnchorID, in data: Data) -> LineByteRange? {
        let token = Array(anchorID.markdownToken.utf8)
        let bytes = Array(data)
        var lineStart = 0
        let count = bytes.count

        while lineStart < count {
            var lineEnd = lineStart
            while lineEnd < count && bytes[lineEnd] != 0x0A {
                lineEnd += 1
            }
            var contentEnd = lineEnd
            if contentEnd > lineStart && bytes[contentEnd - 1] == 0x0D {
                contentEnd -= 1
            }

            var trimmedEnd = contentEnd
            while trimmedEnd > lineStart && (bytes[trimmedEnd - 1] == 0x20 || bytes[trimmedEnd - 1] == 0x09) {
                trimmedEnd -= 1
            }

            let lineLen = trimmedEnd - lineStart
            if lineLen >= token.count {
                let start = trimmedEnd - token.count
                let precededBySpace = start == lineStart || bytes[start - 1] == 0x20 || bytes[start - 1] == 0x09
                if precededBySpace && Array(bytes[start..<trimmedEnd]) == token {
                    return LineByteRange(contentRange: lineStart..<contentEnd)
                }
            }
            lineStart = min(lineEnd + 1, count)
        }
        return nil
    }

    private static func writeAtomically(_ data: Data, to destination: URL) throws {
        let fm = FileManager.default
        let dir = destination.deletingLastPathComponent()
        let tempURL = dir.appendingPathComponent(".tmp-\(UUID().uuidString)-\(destination.lastPathComponent)")
        do {
            try data.write(to: tempURL, options: [])
            let rc = tempURL.path.withCString { src in
                destination.path.withCString { dst in
                    rename(src, dst)
                }
            }
            if rc != 0 {
                throw GitError.ioFailure("Atomic rename failed with errno \(errno)")
            }
        } catch let gitError as GitError {
            try? fm.removeItem(at: tempURL)
            throw gitError
        } catch {
            try? fm.removeItem(at: tempURL)
            throw GitError.ioFailure(error.localizedDescription)
        }
    }
}

/// Concrete local Git bridge conforming to `GitPort`.
public struct FocalGitBridge: GitPort, Sendable {
    public let runner: GitProcessRunner
    public let snapshots: SnapshotRefManager
    public let differ: ASTSemanticDiffer
    public let reverter: SingleTaskReverter

    public init(repoURL: URL, executablePath: String = "/usr/bin/git", codec: any CodecPort = FocalCodec()) {
        let runner = GitProcessRunner(repoURL: repoURL, executablePath: executablePath)
        self.runner = runner
        self.snapshots = SnapshotRefManager(runner: runner)
        self.differ = ASTSemanticDiffer(runner: runner, codec: codec)
        self.reverter = SingleTaskReverter(runner: runner)
    }

    public func createSnapshotRef(label: String) async throws -> GitSnapshotRef {
        try await snapshots.createSnapshotRef(label: label)
    }

    public func listSnapshotRefs() async throws -> [GitSnapshotRef] {
        try await snapshots.listSnapshotRefs()
    }

    public func semanticDiff(fromCommit: String, toCommit: String) async throws -> [SemanticTaskChange] {
        try await differ.diffCommits(fromCommit: fromCommit, toCommit: toCommit)
    }

    public func revertTask(anchorID: AnchorID, inFile relativePath: String, toCommit: String) async throws {
        try await reverter.revertTask(anchorID: anchorID, inFile: relativePath, toCommit: toCommit)
    }
}
