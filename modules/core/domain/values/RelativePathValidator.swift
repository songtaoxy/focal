import Foundation

/// Errors emitted when validating a repository-relative path without subprocesses.
public enum RelativePathError: LocalizedError, Sendable, Equatable {
    case invalidRelativePath(String)

    public var errorDescription: String? {
        switch self {
        case .invalidRelativePath(let path):
            return "非法相对路径：\(path)"
        }
    }
}

/// Pure Foundation repository-relative path validator (no Git subprocess or UI dependency).
public enum RelativePathValidator {
    /// Validates a repo-relative path, rejecting empty values, absolute paths,
    /// backslashes, NUL bytes, traversal segments, and `.git/` access.
    public static func validate(_ relativePath: String) throws -> String {
        guard !relativePath.isEmpty,
              !relativePath.hasPrefix("/"),
              !relativePath.contains("\0"),
              !relativePath.contains("\\") else {
            throw RelativePathError.invalidRelativePath(relativePath)
        }
        let segments = relativePath.split(separator: "/", omittingEmptySubsequences: false)
        for seg in segments {
            if seg.isEmpty || seg == "." || seg == ".." || seg == ".git" {
                throw RelativePathError.invalidRelativePath(relativePath)
            }
        }
        return relativePath
    }
}
