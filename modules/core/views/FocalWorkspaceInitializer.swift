import Foundation

/// Errors emitted while idempotently initializing a Focal workspace directory.
public enum WorkspaceInitializationError: Error, Sendable, Equatable {
    case viewsPathNotDirectory(String)
    case inboxPathIsDirectory(String)
}

/// Summary of files created or preserved during workspace initialization.
public struct WorkspaceInitializationResult: Sendable, Equatable {
    public let createdViewPresetFiles: [String]
    public let skippedViewPresetFiles: [String]
    public let createdInboxFile: Bool

    public var createdAnyFile: Bool {
        !createdViewPresetFiles.isEmpty || createdInboxFile
    }

    public init(
        createdViewPresetFiles: [String],
        skippedViewPresetFiles: [String],
        createdInboxFile: Bool
    ) {
        self.createdViewPresetFiles = createdViewPresetFiles
        self.skippedViewPresetFiles = skippedViewPresetFiles
        self.createdInboxFile = createdInboxFile
    }
}

/// Idempotently creates missing `views/*.json` presets and an initial `inbox.md` without overwriting existing files.
public enum FocalWorkspaceInitializer: Sendable {
    public static let defaultInboxContent = "---\ntitle: Inbox\n---\n\n## Capture\n"

    @discardableResult
    public static func initialize(
        at repoRootURL: URL,
        presets: [ViewSpec] = ViewSpec.builtInDefaults,
        inboxContent: String = defaultInboxContent
    ) throws -> WorkspaceInitializationResult {
        let fm = FileManager.default
        let viewsURL = repoRootURL.appendingPathComponent("views", isDirectory: true)
        var viewsIsDir: ObjCBool = false
        if fm.fileExists(atPath: viewsURL.path, isDirectory: &viewsIsDir) {
            guard viewsIsDir.boolValue else {
                throw WorkspaceInitializationError.viewsPathNotDirectory(viewsURL.path)
            }
        } else {
            try fm.createDirectory(at: viewsURL, withIntermediateDirectories: true)
        }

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

        let inboxURL = repoRootURL.appendingPathComponent("inbox.md", isDirectory: false)
        var inboxIsDir: ObjCBool = false
        let createdInbox: Bool
        if fm.fileExists(atPath: inboxURL.path, isDirectory: &inboxIsDir) {
            if inboxIsDir.boolValue {
                throw WorkspaceInitializationError.inboxPathIsDirectory(inboxURL.path)
            }
            createdInbox = false
        } else {
            try Data(inboxContent.utf8).write(to: inboxURL, options: [.atomic])
            createdInbox = true
        }

        return WorkspaceInitializationResult(
            createdViewPresetFiles: createdPresets.sorted(),
            skippedViewPresetFiles: skippedPresets.sorted(),
            createdInboxFile: createdInbox
        )
    }
}
