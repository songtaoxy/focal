import Foundation

/// Errors emitted while idempotently initializing a Path C Focal workspace directory.
public enum WorkspaceInitializationError: Error, Sendable, Equatable {
    case viewsPathNotDirectory(String)
    case directoryPathIsFile(String)
}

/// Summary of directories and files created or preserved during workspace initialization.
public struct WorkspaceInitializationResult: Sendable, Equatable {
    public let createdViewPresetFiles: [String]
    public let skippedViewPresetFiles: [String]
    public let createdDirectories: [String]
    public let createdInboxFile: Bool
    public let hasLegacyInboxFile: Bool

    public var createdAnyFile: Bool {
        !createdViewPresetFiles.isEmpty || !createdDirectories.isEmpty || createdInboxFile
    }

    public init(
        createdViewPresetFiles: [String],
        skippedViewPresetFiles: [String],
        createdDirectories: [String] = [],
        createdInboxFile: Bool = false,
        hasLegacyInboxFile: Bool = false
    ) {
        self.createdViewPresetFiles = createdViewPresetFiles
        self.skippedViewPresetFiles = skippedViewPresetFiles
        self.createdDirectories = createdDirectories
        self.createdInboxFile = createdInboxFile
        self.hasLegacyInboxFile = hasLegacyInboxFile
    }
}

/// Idempotently creates Path C workspace directories (`views/`, `inbox/`, `areas/`, `archive/`)
/// and `views/*.json` presets without overwriting existing files or forcing legacy `inbox.md`.
public enum FocalWorkspaceInitializer: Sendable {
    public static let pathCDirectories: [String] = ["views", "inbox", "areas", "archive"]
    public static let defaultInboxContent = "---\ntitle: Inbox\n---\n\n## Capture\n"

    @discardableResult
    public static func initialize(
        at repoRootURL: URL,
        presets: [ViewSpec] = ViewSpec.builtInDefaults
    ) throws -> WorkspaceInitializationResult {
        let fm = FileManager.default
        var createdDirs: [String] = []

        for dirName in pathCDirectories {
            let dirURL = repoRootURL.appendingPathComponent(dirName, isDirectory: true)
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: dirURL.path, isDirectory: &isDir) {
                guard isDir.boolValue else {
                    if dirName == "views" {
                        throw WorkspaceInitializationError.viewsPathNotDirectory(dirURL.path)
                    }
                    throw WorkspaceInitializationError.directoryPathIsFile(dirURL.path)
                }
            } else {
                try fm.createDirectory(at: dirURL, withIntermediateDirectories: true)
                createdDirs.append(dirName)
            }
        }

        let viewsURL = repoRootURL.appendingPathComponent("views", isDirectory: true)
        var createdPresets: [String] = []
        var skippedPresets: [String] = []
        for spec in presets {
            try spec.validate()
            let fileName = "\(spec.id).json"
            let targetURL = viewsURL.appendingPathComponent(fileName, isDirectory: false)
            if fm.fileExists(atPath: targetURL.path) {
                skippedPresets.append(fileName)
                continue
            }
            let encoded = try spec.encode()
            try encoded.write(to: targetURL, options: [.atomic])
            createdPresets.append(fileName)
        }

        let legacyInboxURL = repoRootURL.appendingPathComponent("inbox.md", isDirectory: false)
        var legacyIsDir: ObjCBool = false
        let hasLegacyInbox = fm.fileExists(atPath: legacyInboxURL.path, isDirectory: &legacyIsDir) && !legacyIsDir.boolValue

        return WorkspaceInitializationResult(
            createdViewPresetFiles: createdPresets.sorted(),
            skippedViewPresetFiles: skippedPresets.sorted(),
            createdDirectories: createdDirs.sorted(),
            createdInboxFile: false,
            hasLegacyInboxFile: hasLegacyInbox
        )
    }

    /// Optional non-destructive migration copying tasks from legacy `inbox.md` into `inbox/<slug>--<id>.md`.
    /// Existing Path C tasks sharing the same `AnchorID` are skipped; `inbox.md` is kept read-only intact.
    @discardableResult
    public static func migrateLegacyInbox(
        at repoRootURL: URL,
        codec: FocalCodec = FocalCodec()
    ) throws -> Int {
        let fm = FileManager.default
        let legacyURL = repoRootURL.appendingPathComponent("inbox.md", isDirectory: false)
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: legacyURL.path, isDirectory: &isDir), !isDir.boolValue else {
            return 0
        }
        let data = try Data(contentsOf: legacyURL)
        let parsed = try codec.parseDocument(utf8: data, projectPath: "inbox.md")
        guard !parsed.tasks.isEmpty else { return 0 }

        let repo = TaskFileRepository(repoRoot: repoRootURL)
        let existingIDs = Set(repo.scanRepository().taskFiles.map(\.anchorID))
        let inboxDir = repoRootURL.appendingPathComponent("inbox", isDirectory: true)
        try fm.createDirectory(at: inboxDir, withIntermediateDirectories: true)

        var migrated = 0
        for (idx, task) in parsed.tasks.enumerated() where !existingIDs.contains(task.anchorID) {
            let body = task.notes.joined(separator: "\n")
            _ = try repo.createTask(
                title: task.title,
                projectPath: "inbox",
                anchorID: task.anchorID,
                parentAnchorID: task.parentAnchorID,
                section: task.section,
                orderKey: String(format: "%04d", (idx + 1) * 100),
                status: task.status,
                meta: task.meta,
                bodyMarkdown: body
            )
            migrated += 1
        }
        return migrated
    }
}
