import Foundation

/// Isolated error record for a single corrupt or invalid `views/*.json` file.
public struct ViewSpecLoadIssue: Sendable, Equatable {
    public let fileName: String
    public let filePath: String
    public let reason: String

    public init(fileName: String, filePath: String, reason: String) {
        self.fileName = fileName
        self.filePath = filePath
        self.reason = reason
    }
}

/// Result returned after loading a directory or batch of `views/*.json` presets.
public struct ViewSpecLoadResult: Sendable, Equatable {
    public let specs: [ViewSpec]
    public let issues: [ViewSpecLoadIssue]
    public let usedFallback: Bool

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
        guard fm.fileExists(atPath: directoryURL.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            let issue = ViewSpecLoadIssue(
                fileName: directoryURL.lastPathComponent,
                filePath: directoryURL.path,
                reason: "directory missing or not a directory"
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
                reason: "failed to read directory: \(error)"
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
                    reason: "failed to read file: \(error)"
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
                        reason: "duplicate view id '\(spec.id)'"
                    ))
                    continue
                }
                specsByID[spec.id] = spec
            } catch {
                issues.append(ViewSpecLoadIssue(
                    fileName: entry.fileName,
                    filePath: entry.filePath,
                    reason: String(describing: error)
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
