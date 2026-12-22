import Foundation

extension TaskFileRepository {
    /// Scans `inbox/`, recursive `areas/`, and flat `archive/YYYY-MM/` into hierarchical projects and tasks.
    public func scanRepository() -> PathCRepositoryScan {
        let fm = FileManager.default
        var projectsByPath: [String: ProjectNode] = [:]
        var tasks: [TaskFileDocument] = []
        var mtimes: [String: Double] = [:]
        var hashes: [String: String] = [:]

        for rootName in ["inbox", "areas", archiveDir] {
            let rootURL = repoRoot.appendingPathComponent(rootName, isDirectory: true)
            guard fm.fileExists(atPath: rootURL.path),
                  let enumerator = fm.enumerator(
                    at: rootURL,
                    includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey],
                    options: [.skipsHiddenFiles]
                  ) else { continue }
            for case let itemURL as URL in enumerator {
                let rel = relativePath(of: itemURL)
                let vals = try? itemURL.resourceValues(forKeys: [.isDirectoryKey, .contentModificationDateKey])
                if vals?.isDirectory == true {
                    if rootName == "areas" && projectsByPath[rel] == nil {
                        projectsByPath[rel] = ProjectNodeCodec.inferred(projectPath: rel)
                    }
                    continue
                }
                guard itemURL.pathExtension.lowercased() == "md" else { continue }
                let mtime = vals?.contentModificationDate?.timeIntervalSince1970 ?? 0
                guard let data = try? Data(contentsOf: itemURL) else { continue }
                if itemURL.lastPathComponent == "_project.md" {
                    let projPath = TaskFrontmatterCodec.inferProjectPath(fromFilePath: rel)
                    if let node = try? ProjectNodeCodec.parse(data: data, projectPath: projPath, metaMtime: mtime) {
                        projectsByPath[projPath] = node
                    }
                    continue
                }
                guard !itemURL.lastPathComponent.hasPrefix("_") else { continue }
                if let doc = try? TaskFrontmatterCodec.parse(data: data, filePath: rel) {
                    tasks.append(doc)
                    mtimes[rel] = mtime
                    hashes[rel] = fnv1aHex(data)
                }
            }
        }
        return PathCRepositoryScan(
            projects: projectsByPath.values.sorted { $0.projectPath < $1.projectPath },
            taskFiles: tasks.sorted { $0.filePath < $1.filePath },
            mtimesByPath: mtimes,
            hashesByPath: hashes
        )
    }

    public func collectSubtree(rootAnchorID: AnchorID, from allTasks: [TaskFileDocument]) -> [TaskFileDocument] {
        let byID = Dictionary(uniqueKeysWithValues: allTasks.map { ($0.anchorID, $0) })
        let childrenMap = Dictionary(grouping: allTasks.filter { $0.parentAnchorID != nil }, by: { $0.parentAnchorID! })
        guard let root = byID[rootAnchorID] else { return [] }
        var result: [TaskFileDocument] = []
        var visited: Set<AnchorID> = []
        var stack: [TaskFileDocument] = [root]
        while let node = stack.popLast() {
            guard visited.insert(node.anchorID).inserted else { continue }
            result.append(node)
            if let kids = childrenMap[node.anchorID] { stack.append(contentsOf: kids) }
        }
        return result
    }

    func safeURL(_ rel: String) throws -> URL {
        let clean = rel.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\\", with: "/")
        if clean.isEmpty || clean.hasPrefix("/") || clean.split(separator: "/").contains("..") {
            throw PathCCodecError.unsafeRelativePath(rel)
        }
        return repoRoot.appendingPathComponent(clean)
    }

    func relativePath(of url: URL) -> String {
        let base = repoRoot.standardizedFileURL.path
        let full = url.standardizedFileURL.path
        guard full.hasPrefix(base) else { return url.lastPathComponent }
        var tail = String(full.dropFirst(base.count))
        while tail.hasPrefix("/") { tail.removeFirst() }
        return tail
    }

    func writeAtomic(_ data: Data, to url: URL) throws {
        let fm = FileManager.default
        let dir = url.deletingLastPathComponent()
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let tmp = dir.appendingPathComponent(".\(url.lastPathComponent).tmp-\(UUID().uuidString)")
        try data.write(to: tmp, options: [.atomic])
        if fm.fileExists(atPath: url.path) { _ = try fm.replaceItemAt(url, withItemAt: tmp) }
        else { try fm.moveItem(at: tmp, to: url) }
    }

    func fnv1aHex(_ data: Data) -> String {
        var h: UInt64 = 0xcbf29ce484222325
        for b in data { h ^= UInt64(b); h &*= 0x100000001b3 }
        return String(format: "%016llx", h)
    }
}
