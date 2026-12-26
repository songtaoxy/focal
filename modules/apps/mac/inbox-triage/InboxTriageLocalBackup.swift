#if os(macOS)
import FocalCore
import Foundation

/// Subprocess-free local backup & atomic rollback store for inbox triage apply batches.
/// Keeps backups in memory with a mirroring copy under `temporaryDirectory` (MAS sandbox safe).
final class InboxTriageLocalBackup: @unchecked Sendable {
    static let refPrefix = "refs/focal-snapshots/"

    struct SnapshotEntry: Sendable {
        let ref: GitSnapshotRef
        let backupDirURL: URL
        var fileContents: [String: Data]
        var postApplyPaths: Set<String>
    }

    private let lock = NSLock()
    private var snapshots: [String: SnapshotEntry] = [:]

    func createSnapshot(repoURL: URL, label: String) throws -> GitSnapshotRef {
        let stdRoot = repoURL.standardizedFileURL
        let captured = try Self.captureMarkdownFiles(in: stdRoot)
        let refName = "\(Self.refPrefix)\(label)"
        let token = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(12)).lowercased()
        let ref = GitSnapshotRef(name: refName, commitHash: token)
        let backupDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("focal-triage-backups", isDirectory: true)
            .appendingPathComponent("\(label)-\(token)", isDirectory: true)

        try FileManager.default.createDirectory(at: backupDir, withIntermediateDirectories: true)
        for (relPath, data) in captured {
            let valid = try RelativePathValidator.validate(relPath)
            let dst = backupDir.appendingPathComponent(valid)
            try FileManager.default.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: dst, options: [.atomic])
        }

        let entry = SnapshotEntry(
            ref: ref,
            backupDirURL: backupDir,
            fileContents: captured,
            postApplyPaths: Set(captured.keys)
        )
        lock.lock()
        snapshots[refName] = entry
        lock.unlock()
        return ref
    }

    func recordPostApplyState(refName: String, repoURL: URL) {
        let stdRoot = repoURL.standardizedFileURL
        let afterPaths = (try? Self.listMarkdownRelativePaths(in: stdRoot)) ?? []
        lock.lock()
        snapshots[refName]?.postApplyPaths = afterPaths
        lock.unlock()
    }

    func rollback(toRef refName: String, repoURL: URL) throws {
        guard refName.hasPrefix(Self.refPrefix) else {
            throw InboxTriageStoreError.invalidSnapshotRef(refName)
        }
        lock.lock()
        let entry = snapshots[refName]
        lock.unlock()
        guard let entry else {
            throw InboxTriageStoreError.missingSnapshot
        }

        let stdRoot = repoURL.standardizedFileURL
        let fm = FileManager.default
        let currentPaths = (try? Self.listMarkdownRelativePaths(in: stdRoot)) ?? []
        let createdDuringApply = entry.postApplyPaths.union(currentPaths).subtracting(entry.fileContents.keys)

        for relPath in createdDuringApply {
            guard let valid = try? RelativePathValidator.validate(relPath) else { continue }
            let target = stdRoot.appendingPathComponent(valid)
            if fm.fileExists(atPath: target.path) {
                try? fm.removeItem(at: target)
            }
        }

        for (relPath, memoryData) in entry.fileContents {
            let valid = try RelativePathValidator.validate(relPath)
            let target = stdRoot.appendingPathComponent(valid)
            let backupFile = entry.backupDirURL.appendingPathComponent(valid)
            let dataToRestore = (try? Data(contentsOf: backupFile)) ?? memoryData
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Self.writeAtomically(dataToRestore, to: target)
        }
    }

    private static func listMarkdownRelativePaths(in rootURL: URL) throws -> Set<String> {
        let fm = FileManager.default
        let rootPath = rootURL.path.hasSuffix("/") ? rootURL.path : rootURL.path + "/"
        guard let enumerator = fm.enumerator(
            at: rootURL,
            includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var result = Set<String>()
        while let url = enumerator.nextObject() as? URL {
            let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey])
            if values?.isDirectory == true {
                let name = url.lastPathComponent
                if name == ".git" || name == ".focal" || name == ".Trash" {
                    enumerator.skipDescendants()
                }
                continue
            }
            guard values?.isRegularFile == true, url.pathExtension.lowercased() == "md" else { continue }
            let full = url.standardizedFileURL.path
            guard full.hasPrefix(rootPath) else { continue }
            result.insert(String(full.dropFirst(rootPath.count)))
        }
        return result
    }

    private static func captureMarkdownFiles(in rootURL: URL) throws -> [String: Data] {
        let paths = try listMarkdownRelativePaths(in: rootURL)
        var captured: [String: Data] = [:]
        captured.reserveCapacity(paths.count)
        for relPath in paths {
            guard let valid = try? RelativePathValidator.validate(relPath) else { continue }
            let fileURL = rootURL.appendingPathComponent(valid)
            captured[valid] = try Data(contentsOf: fileURL)
        }
        return captured
    }

    private static func writeAtomically(_ data: Data, to fileURL: URL) throws {
        let tempURL = fileURL.deletingLastPathComponent()
            .appendingPathComponent(".tmp-\(UUID().uuidString)-\(fileURL.lastPathComponent)")
        do {
            try data.write(to: tempURL, options: [])
            let rc = tempURL.path.withCString { src in
                fileURL.path.withCString { dst in rename(src, dst) }
            }
            guard rc == 0 else {
                throw InboxTriageStoreError.atomicWriteFailed("errno \(errno)")
            }
        } catch {
            try? FileManager.default.removeItem(at: tempURL)
            throw error
        }
    }
}
#endif
