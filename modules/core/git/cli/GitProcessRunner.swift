import Foundation

/// Errors emitted by controlled local Git operations (`modules/core/git/`).
public enum GitError: Error, Sendable, Equatable {
    case unsupportedPlatform
    case invalidRefName(String)
    case invalidCommitish(String)
    case invalidRelativePath(String)
    case commandFailed(exitCode: Int32, stderr: String, arguments: [String])
    case anchorNotFound(AnchorID, String)
    case ioFailure(String)
}

/// Captured result of a single controlled `git` invocation.
public struct GitCommandResult: Sendable, Equatable {
    public let exitCode: Int32
    public let stdout: Data
    public let stderr: Data

    public init(exitCode: Int32, stdout: Data, stderr: Data) {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
    }

    public var stdoutString: String {
        String(data: stdout, encoding: .utf8) ?? ""
    }

    public var stderrString: String {
        String(data: stderr, encoding: .utf8) ?? ""
    }
}

/// Shell-injection-free `git` subprocess runner using explicit argv arrays only.
public struct GitProcessRunner: Sendable {
    public let repoURL: URL
    public let executablePath: String

    public init(repoURL: URL, executablePath: String = "/usr/bin/git") {
        self.repoURL = repoURL
        self.executablePath = executablePath
    }

    /// Runs `git -C <repoPath> <arguments...>` without invoking any shell.
    @discardableResult
    public func run(
        _ arguments: [String],
        allowFailure: Bool = false
    ) async throws -> GitCommandResult {
        #if os(macOS)
        let repoPath = repoURL.path
        let exePath = executablePath
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: exePath)
                process.arguments = ["-C", repoPath] + arguments
                process.environment = [
                    "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
                    "GIT_TERMINAL_PROMPT": "0",
                    "LC_ALL": "C",
                ]

                let stdoutPipe = Pipe()
                let stderrPipe = Pipe()
                process.standardOutput = stdoutPipe
                process.standardError = stderrPipe
                process.standardInput = FileHandle.nullDevice

                do {
                    try process.run()
                } catch {
                    continuation.resume(throwing: GitError.ioFailure(error.localizedDescription))
                    return
                }

                // Drain stdout and stderr concurrently to prevent pipe deadlocks.
                final class PipeBuffer: @unchecked Sendable {
                    var data = Data()
                }
                let outBuffer = PipeBuffer()
                let errBuffer = PipeBuffer()
                let group = DispatchGroup()

                group.enter()
                DispatchQueue.global(qos: .utility).async {
                    outBuffer.data = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                    group.leave()
                }

                group.enter()
                DispatchQueue.global(qos: .utility).async {
                    errBuffer.data = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                    group.leave()
                }

                process.waitUntilExit()
                group.wait()

                let result = GitCommandResult(
                    exitCode: process.terminationStatus,
                    stdout: outBuffer.data,
                    stderr: errBuffer.data
                )
                if !allowFailure && result.exitCode != 0 {
                    continuation.resume(throwing: GitError.commandFailed(
                        exitCode: result.exitCode,
                        stderr: result.stderrString.trimmingCharacters(in: .whitespacesAndNewlines),
                        arguments: arguments
                    ))
                } else {
                    continuation.resume(returning: result)
                }
            }
        }
        #else
        throw GitError.unsupportedPlatform
        #endif
    }

    /// Validates a single Git ref segment against injection and invalid ref syntax.
    public static func validateRefSegment(_ segment: String) throws -> String {
        guard !segment.isEmpty,
              !segment.hasPrefix("-"),
              !segment.hasPrefix("."),
              !segment.hasSuffix("."),
              !segment.hasSuffix(".lock"),
              !segment.contains(".."),
              !segment.contains("@{"),
              !segment.contains("/") else {
            throw GitError.invalidRefName(segment)
        }
        let forbidden = CharacterSet(charactersIn: " ~^:?*[\\")
            .union(.controlCharacters)
            .union(.whitespacesAndNewlines)
        if segment.rangeOfCharacter(from: forbidden) != nil {
            throw GitError.invalidRefName(segment)
        }
        return segment
    }

    /// Validates a commitish token (hash, tag, branch, or snapshot ref).
    public static func validateCommitish(_ rev: String) throws -> String {
        guard !rev.isEmpty,
              !rev.hasPrefix("-"),
              !rev.contains(".."),
              !rev.contains("\0") else {
            throw GitError.invalidCommitish(rev)
        }
        let forbidden = CharacterSet.whitespacesAndNewlines
            .union(.controlCharacters)
            .union(CharacterSet(charactersIn: ";|&`$()<>"))
        if rev.rangeOfCharacter(from: forbidden) != nil {
            throw GitError.invalidCommitish(rev)
        }
        return rev
    }

    /// Validates a repo-relative path, rejecting traversal and `.git/` access.
    public static func validateRelativePath(_ relativePath: String) throws -> String {
        guard !relativePath.isEmpty,
              !relativePath.hasPrefix("/"),
              !relativePath.contains("\0"),
              !relativePath.contains("\\") else {
            throw GitError.invalidRelativePath(relativePath)
        }
        let segments = relativePath.split(separator: "/", omittingEmptySubsequences: false)
        for seg in segments {
            if seg.isEmpty || seg == "." || seg == ".." || seg == ".git" {
                throw GitError.invalidRelativePath(relativePath)
            }
        }
        return relativePath
    }
}
