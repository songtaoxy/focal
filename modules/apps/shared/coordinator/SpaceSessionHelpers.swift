import Foundation
import FocalCore

extension SpaceSession {
    static func defaultDatabaseURL(for spaceID: String) -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let safeID = AtomicFileWriter.sanitizeFileComponent(spaceID)
        return base
            .appendingPathComponent("Focal", isDirectory: true)
            .appendingPathComponent("spaces", isDirectory: true)
            .appendingPathComponent(safeID, isDirectory: true)
            .appendingPathComponent("index.sqlite", isDirectory: false)
    }

    static func nextToggledStatus(from status: TaskStatus) -> TaskStatus {
        switch status {
        case .todo, .doing, .blocked: return .done
        case .done, .canceled: return .todo
        }
    }

    static func applyingPrivacy(_ compiled: CompiledViewQuery, includePrivate: Bool?) -> CompiledViewQuery {
        guard let includePrivate, includePrivate != compiled.filter.includePrivate else {
            return compiled
        }
        let f = compiled.filter
        return CompiledViewQuery(
            specID: compiled.specID,
            filter: TaskFilter(
                statuses: f.statuses,
                priorities: f.priorities,
                tags: f.tags,
                projectPathPrefix: f.projectPathPrefix,
                searchQuery: f.searchQuery,
                includePrivate: includePrivate
            ),
            groupBy: compiled.groupBy,
            sortBy: compiled.sortBy,
            columns: compiled.columns,
            showLeafRollup: compiled.showLeafRollup
        )
    }

    static func isHiddenPath(_ relativePath: String) -> Bool {
        relativePath.split(separator: "/").contains { $0.hasPrefix(".") }
    }

    static func fileExists(at url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
    }

    static func fileModificationTime(at url: URL) -> Double {
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
    }

    /// Dual-lane 64-bit FNV-1a digest with byte length prefix for fast change detection.
    static func contentHashHex(for data: Data) -> String {
        var h1: UInt64 = 0xcbf29ce484222325
        var h2: UInt64 = 0x84222325cbf29ce4
        let prime: UInt64 = 0x100000001b3
        for byte in data {
            h1 ^= UInt64(byte)
            h1 &*= prime
            h2 ^= UInt64(byte &+ 0x9e)
            h2 &*= prime
        }
        return String(format: "fnv-%x-%016llx%016llx", data.count, h1, h2)
    }

    /// Synchronously walks non-hidden `.md` files (isolated from async contexts for Swift 6).
    static func collectMarkdownFiles(under rootURL: URL) -> [(url: URL, relativePath: String)] {
        let fm = FileManager.default
        let resolvedRoot = rootURL.resolvingSymlinksInPath().standardizedFileURL
        let rootPrefix = resolvedRoot.path.hasSuffix("/") ? resolvedRoot.path : resolvedRoot.path + "/"
        guard let enumerator = fm.enumerator(
            at: resolvedRoot,
            includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        var results: [(url: URL, relativePath: String)] = []
        for case let itemURL as URL in enumerator {
            guard let values = try? itemURL.resourceValues(forKeys: [.isRegularFileKey]),
                  values.isRegularFile == true,
                  itemURL.pathExtension.lowercased() == "md" else {
                continue
            }
            let fullPath = itemURL.resolvingSymlinksInPath().standardizedFileURL.path
            guard fullPath.hasPrefix(rootPrefix) else { continue }
            let relative = String(fullPath.dropFirst(rootPrefix.count))
            guard !relative.isEmpty, !isHiddenPath(relative) else { continue }
            results.append((url: itemURL, relativePath: relative))
        }
        return results.sorted { $0.relativePath < $1.relativePath }
    }
}
