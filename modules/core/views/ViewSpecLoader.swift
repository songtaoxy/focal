import Foundation

/// Category distinguishing first-time uninitialized directories from corrupt or duplicate view specs.
public enum ViewSpecLoadIssueKind: String, Sendable, Equatable, Codable {
    case missingViewsDirectory
    case unreadableDirectory
    case unreadableFile
    case invalidSpec
    case duplicateViewID
}

/// Isolated error record for a single corrupt or invalid `views/*.json` file.
public struct ViewSpecLoadIssue: Sendable, Equatable {
    public let fileName: String
    public let filePath: String
    public let reason: String
    public let kind: ViewSpecLoadIssueKind

    public init(
        fileName: String,
        filePath: String,
        reason: String,
        kind: ViewSpecLoadIssueKind = .invalidSpec
    ) {
        self.fileName = fileName
        self.filePath = filePath
        self.reason = reason
        self.kind = kind
    }
}

public extension Collection where Element == ViewSpecLoadIssue {
    /// True when the only reported issue is a missing `views/` directory (first-time normal folder).
    var isMissingViewsDirectoryOnly: Bool {
        !isEmpty && allSatisfy { $0.kind == .missingViewsDirectory }
    }

    /// True when at least one issue reflects corrupt JSON, duplicate view IDs, or read failures.
    var hasCorruptOrDuplicateIssues: Bool {
        contains { $0.kind != .missingViewsDirectory }
    }

    /// Count of issues unrelated to a missing `views/` directory.
    var corruptOrDuplicateCount: Int {
        reduce(0) { count, issue in
            issue.kind == .missingViewsDirectory ? count : count + 1
        }
    }
}

/// Result returned after loading a directory or batch of `views/*.json` presets.
public struct ViewSpecLoadResult: Sendable, Equatable {
    public let specs: [ViewSpec]
    public let issues: [ViewSpecLoadIssue]
    public let usedFallback: Bool

    public var isMissingViewsDirectoryOnly: Bool { issues.isMissingViewsDirectoryOnly }
    public var hasCorruptOrDuplicateIssues: Bool { issues.hasCorruptOrDuplicateIssues }

    public init(specs: [ViewSpec], issues: [ViewSpecLoadIssue], usedFallback: Bool) {
        self.specs = specs
        self.issues = issues
        self.usedFallback = usedFallback
    }
}

/// Fault-isolated loader for declarative `views/*.json` preset directories.
public struct ViewSpecLoader: Sendable {
    public let fallbackPresets: [ViewSpec]

    public init(fallbackPresets: [ViewSpec] = ViewSpec.builtInDefaults) {
        self.fallbackPresets = fallbackPresets
    }

    /// Loads every `*.json` file in `directoryURL`, isolating broken files and falling back if empty.
    public func loadDirectory(at directoryURL: URL) -> ViewSpecLoadResult {
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        let exists = fm.fileExists(atPath: directoryURL.path, isDirectory: &isDirectory)
        guard exists, isDirectory.boolValue else {
            let issue = ViewSpecLoadIssue(
                fileName: directoryURL.lastPathComponent,
                filePath: directoryURL.path,
                reason: exists ? "views path exists but is not a directory" : "directory missing",
                kind: exists ? .unreadableDirectory : .missingViewsDirectory
            )
            return ViewSpecLoadResult(specs: fallbackPresets, issues: [issue], usedFallback: true)
        }

        let urls: [URL]
        do {
            urls = try fm.contentsOfDirectory(
                at: directoryURL,
                includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles]
            )
            .filter { $0.pathExtension.lowercased() == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        } catch {
            let issue = ViewSpecLoadIssue(
                fileName: directoryURL.lastPathComponent,
                filePath: directoryURL.path,
                reason: "failed to read directory: \(error)",
                kind: .unreadableDirectory
            )
            return ViewSpecLoadResult(specs: fallbackPresets, issues: [issue], usedFallback: true)
        }

        var entries: [(fileName: String, filePath: String, data: Data)] = []
        var issues: [ViewSpecLoadIssue] = []

        for url in urls {
            do {
                let values = try url.resourceValues(forKeys: [.isRegularFileKey])
                guard values.isRegularFile == true else { continue }
                let data = try Data(contentsOf: url)
                entries.append((fileName: url.lastPathComponent, filePath: url.path, data: data))
            } catch {
                issues.append(ViewSpecLoadIssue(
                    fileName: url.lastPathComponent,
                    filePath: url.path,
                    reason: "failed to read file: \(error)",
                    kind: .unreadableFile
                ))
            }
        }

        let decoded = loadEntries(entries)
        return ViewSpecLoadResult(
            specs: decoded.specs,
            issues: issues + decoded.issues,
            usedFallback: decoded.usedFallback
        )
    }

    /// Pure in-memory loader used by tests and sync pipelines.
    public func loadDataEntries(_ entries: [(fileName: String, data: Data)]) -> ViewSpecLoadResult {
        loadEntries(entries.map { (fileName: $0.fileName, filePath: $0.fileName, data: $0.data) })
    }

    private func loadEntries(_ entries: [(fileName: String, filePath: String, data: Data)]) -> ViewSpecLoadResult {
        var specsByID: [String: ViewSpec] = [:]
        var issues: [ViewSpecLoadIssue] = []

        let ordered = entries.sorted { $0.fileName < $1.fileName }
        for entry in ordered {
            do {
                let spec = try ViewSpec.decode(from: entry.data)
                if specsByID[spec.id] != nil {
                    issues.append(ViewSpecLoadIssue(
                        fileName: entry.fileName,
                        filePath: entry.filePath,
                        reason: "duplicate view id '\(spec.id)'",
                        kind: .duplicateViewID
                    ))
                    continue
                }
                specsByID[spec.id] = spec
            } catch {
                issues.append(ViewSpecLoadIssue(
                    fileName: entry.fileName,
                    filePath: entry.filePath,
                    reason: String(describing: error),
                    kind: .invalidSpec
                ))
            }
        }

        if specsByID.isEmpty {
            return ViewSpecLoadResult(specs: fallbackPresets, issues: issues, usedFallback: true)
        }

        let sortedSpecs = specsByID.values.sorted { $0.id < $1.id }
        return ViewSpecLoadResult(specs: sortedSpecs, issues: issues, usedFallback: false)
    }
}
