import Foundation
import FocalCore
import MTableKernel

/// Summary produced after non-destructively importing a v3 Markdown Vault into `focal.mtable`.
public struct V3VaultMigrationReport: Sendable, Equatable {
    public let packageURL: URL
    public var scannedMarkdownCount = 0
    public var skippedPlainNoteCount = 0
    public var importedTaskCount = 0
    public var skippedExistingTaskCount = 0
    public var importedProjectCount = 0
    public var skippedExistingProjectCount = 0
    public var healedTaskIDCount = 0
    public var healedProjectIDCount = 0
    public var modifiedMarkdownPaths: [String] = []
    public var errors: [String] = []

    public init(packageURL: URL) { self.packageURL = packageURL }
}

/// Non-destructive migrator importing `task: Y` / `clip: Y` and `focal_project.md` into `focal.mtable`.
/// Leaves original `.md` files byte-identical except when atomically inserting a missing `id`.
public enum V3VaultToMTableMigrator {
    public static func migrate(
        vaultRootURL: URL,
        sidecarPolicy: SidecarLocationPolicy = FocalMTableSchemaBootstrap.defaultSidecarPolicy(),
        storagePolicy: StoragePolicyConfig = .default,
        idGenerator: UniqueIDGenerator = .shared,
        fileManager: FileManager = .default
    ) async throws -> V3VaultMigrationReport {
        let stdVault = vaultRootURL.standardizedFileURL
        let bootstrap = try FocalMTableSchemaBootstrap.bootstrap(
            vaultRootURL: stdVault, sidecarPolicy: sidecarPolicy, storagePolicy: storagePolicy
        )
        let taskStore = bootstrap.primaryStore
        let projectsStore: PackageStore? = try bootstrap.catalog.entry(id: FocalMTableIdentifiers.projectsTableID).map {
            try PackageStore.open(at: try PackageMultiTableStore.tableURL(for: $0, in: bootstrap.packageURL), policy: storagePolicy)
        }
        let existingTasks = LegacyPackageReader.snapshotRows(await taskStore.snapshot)
        var taskIDs = Set(existingTasks.map(\.id).map(\.rawValue))
            .union(existingTasks.compactMap { nonEmpty($0.rawCells[FocalMTableColumns.uid] ?? nil) })
        let existingProjects: [(id: RowID, rawCells: [ColumnID: String?])] = if let projectsStore { LegacyPackageReader.snapshotRows(await projectsStore.snapshot) } else { [] }
        var projectIDs = Set(existingProjects.map(\.id).map(\.rawValue))
            .union(existingProjects.compactMap { nonEmpty($0.rawCells[FocalMTableColumns.projectUID] ?? nil) })

        var report = V3VaultMigrationReport(packageURL: bootstrap.packageURL)
        let isoNow = ISO8601DateFormatter().string(from: Date())
        for fileURL in collectMarkdownFiles(in: stdVault, fileManager: fileManager) {
            report.scannedMarkdownCount += 1
            let relPath = relativePath(of: fileURL, vaultRootURL: stdVault)
            do {
                if ProjectNodeCodec.isProjectMetaFile(fileURL.lastPathComponent) {
                    try await importProject(fileURL, relPath: relPath, projectsStore: projectsStore, existingIDs: &projectIDs, isoNow: isoNow, idGen: idGenerator, report: &report)
                    continue
                }
                // Zero-copy 1KB POSIX pread gate: plain notes are never read in full or modified.
                guard RecordHeaderSniffer.sniffV2(url: fileURL) != nil else { report.skippedPlainNoteCount += 1; continue }
                let rawData = try Data(contentsOf: fileURL)
                guard var yaml = parseFrontmatterDictionary(rawData) else { report.skippedPlainNoteCount += 1; continue }
                let taskUID = try resolveOrHealID(url: fileURL, relPath: relPath, rawData: rawData, yaml: &yaml, prefix: "TSK", idGen: idGenerator, healedCount: &report.healedTaskIDCount, modified: &report.modifiedMarkdownPaths)
                let mapped = FocalYAMLRowMapper.yamlToRow(yaml, sourceMarkdownPath: relPath, fallbackRowID: RowID(taskUID))
                if taskIDs.contains(mapped.rowID.rawValue) || taskIDs.contains(taskUID) { report.skippedExistingTaskCount += 1; continue }
                _ = try await taskStore.appendAndCommit(operation: .insertRow(rowID: mapped.rowID, rawCells: mapped.rawCells, atIndex: nil))
                taskIDs.insert(taskUID); taskIDs.insert(mapped.rowID.rawValue)
                report.importedTaskCount += 1
            } catch {
                report.errors.append("\(relPath): \(error.localizedDescription)")
            }
        }
        return report
    }

    private static func importProject(
        _ fileURL: URL, relPath: String, projectsStore: PackageStore?, existingIDs: inout Set<String>,
        isoNow: String, idGen: UniqueIDGenerator, report: inout V3VaultMigrationReport
    ) async throws {
        let rawData = try Data(contentsOf: fileURL)
        guard var yaml = parseFrontmatterDictionary(rawData) else { return }
        let projectUID = try resolveOrHealID(url: fileURL, relPath: relPath, rawData: rawData, yaml: &yaml, prefix: "PRJ", idGen: idGen, healedCount: &report.healedProjectIDCount, modified: &report.modifiedMarkdownPaths)
        if existingIDs.contains(projectUID) { report.skippedExistingProjectCount += 1; return }
        let projDir = ProjectNodeCodec.normalizeProjectPath(relPath)
        let fallbackTitle = projDir.split(separator: "/").last.map(String.init) ?? "root"
        let cells: [ColumnID: String?] = [
            FocalMTableColumns.projectUID: projectUID,
            FocalMTableColumns.projectTitle: nonEmpty(yaml["title"]) ?? fallbackTitle,
            FocalMTableColumns.projectPath: projDir.isEmpty ? nil : EntityAndPathFieldCodec.normalizePath(projDir),
            FocalMTableColumns.projectStatus: nonEmpty(yaml["status"]) ?? "active",
            FocalMTableColumns.projectUpdated: isoNow
        ]
        if let projectsStore {
            _ = try await projectsStore.appendAndCommit(operation: .insertRow(rowID: RowID(projectUID), rawCells: cells, atIndex: nil))
            existingIDs.insert(projectUID); report.importedProjectCount += 1
        }
    }

    private static func resolveOrHealID(
        url: URL, relPath: String, rawData: Data, yaml: inout [String: String], prefix: String,
        idGen: UniqueIDGenerator, healedCount: inout Int, modified: inout [String]
    ) throws -> String {
        if let existing = nonEmpty(yaml["id"]) { return existing } // Preserve 6-char Crockford / existing ID verbatim.
        let newID = idGen.nextID(prefix: prefix)
        if try patchMissingIDAtomically(at: url, rawData: rawData, newID: newID) {
            healedCount += 1; modified.append(relPath)
        }
        yaml["id"] = newID
        return newID
    }

    private static func collectMarkdownFiles(in root: URL, fileManager: FileManager) -> [URL] {
        guard let enumerator = fileManager.enumerator(
            at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]
        ) else { return [] }
        var urls: [URL] = []
        for case let url as URL in enumerator {
            let name = url.lastPathComponent
            if name == FocalMTableIdentifiers.packageDirectoryName || name == ".git" || name == ".worktrees" || name == "node_modules" {
                enumerator.skipDescendants(); continue
            }
            if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true { continue }
            if url.pathExtension.lowercased() == "md" { urls.append(url.standardizedFileURL) }
        }
        return urls.sorted { $0.path < $1.path }
    }

    static func parseFrontmatterDictionary(_ data: Data) -> [String: String]? {
        guard let text = String(data: data, encoding: .utf8) else { return nil }
        let stripped = text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
        let lines = stripped.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        guard let first = lines.first, first.trimmingCharacters(in: .whitespaces) == "---" else { return nil }
        var dict: [String: String] = [:]
        var closed = false
        for rawLine in lines.dropFirst() {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed == "---" || trimmed == "..." { closed = true; break }
            if trimmed.isEmpty || trimmed.hasPrefix("#") || rawLine.hasPrefix(" ") || rawLine.hasPrefix("\t") { continue }
            guard let colon = trimmed.firstIndex(of: ":") else { continue }
            let key = trimmed[..<colon].trimmingCharacters(in: .whitespaces)
            let rawVal = trimmed[trimmed.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if !key.isEmpty { dict[key] = unquoteYAMLValue(rawVal) }
        }
        return closed ? dict : nil
    }

    /// Atomically inserts or fills a missing `id:` line without altering any other frontmatter line or body bytes.
    static func patchMissingIDAtomically(at url: URL, rawData: Data, newID: String) throws -> Bool {
        let bytes = [UInt8](rawData)
        let bomEnd = (bytes.count >= 3 && bytes[0] == 0xEF && bytes[1] == 0xBB && bytes[2] == 0xBF) ? 3 : 0
        guard let text = String(bytes: bytes[bomEnd...], encoding: .utf8) else { return false }
        let eol = text.contains("\r\n") ? "\r\n" : "\n"
        var lines: [(start: Int, end: Int, raw: String, trimmed: String)] = []
        var i = bomEnd
        while i < bytes.count {
            let start = i
            while i < bytes.count && bytes[i] != 0x0A { i += 1 }
            let contentEnd = (i > start && bytes[i - 1] == 0x0D) ? i - 1 : i
            let end = i < bytes.count ? i + 1 : i
            let raw = String(bytes: bytes[start..<contentEnd], encoding: .utf8) ?? ""
            lines.append((start, end, raw, raw.trimmingCharacters(in: .whitespaces)))
            i = end
        }
        guard lines.first?.trimmed == "---",
              let closeIdx = lines.dropFirst().firstIndex(where: { $0.trimmed == "---" || $0.trimmed == "..." }) else { return false }
        var patched = Data()
        if let existingIdx = lines[1..<closeIdx].firstIndex(where: { !$0.raw.hasPrefix(" ") && !$0.raw.hasPrefix("\t") && $0.trimmed.hasPrefix("id:") }) {
            let target = lines[existingIdx]
            if nonEmpty(unquoteYAMLValue(String(target.trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces))) != nil { return false }
            patched.append(contentsOf: bytes[0..<target.start])
            patched.append(Data("id: \(newID)\(eol)".utf8))
            patched.append(contentsOf: bytes[target.end...])
        } else {
            patched.append(contentsOf: bytes[0..<lines[closeIdx].start])
            patched.append(Data("id: \(newID)\(eol)".utf8))
            patched.append(contentsOf: bytes[lines[closeIdx].start...])
        }
        try patched.write(to: url, options: .atomic)
        return true
    }

    private static func unquoteYAMLValue(_ raw: String) -> String {
        if raw.count >= 2 && raw.hasPrefix("\"") && raw.hasSuffix("\"") {
            return String(raw.dropFirst().dropLast()).replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\\\", with: "\\")
        }
        if raw.count >= 2 && raw.hasPrefix("'") && raw.hasSuffix("'") {
            return String(raw.dropFirst().dropLast()).replacingOccurrences(of: "''", with: "'")
        }
        return raw.range(of: " #").map { raw[..<$0.lowerBound].trimmingCharacters(in: .whitespaces) } ?? raw
    }

    private static func relativePath(of url: URL, vaultRootURL: URL) -> String {
        let root = vaultRootURL.standardizedFileURL.path
        let target = url.standardizedFileURL.path
        let prefix = root.hasSuffix("/") ? root : root + "/"
        return EntityAndPathFieldCodec.normalizePath(target.hasPrefix(prefix) ? String(target.dropFirst(prefix.count)) : url.lastPathComponent)
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty, trimmed != "null", trimmed != "~" else { return nil }
        return trimmed
    }
}
