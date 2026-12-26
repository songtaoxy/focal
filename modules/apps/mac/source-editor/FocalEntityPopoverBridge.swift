#if os(macOS)
import AppKit
import FocalVaultBridge
import Foundation
import MTableKernel
import MTableMacWorkbench
import SwiftUI

/// Outcome of resolving or lazily materializing a task's source Markdown file.
struct FocalLazySourceMarkdownResult: Sendable, Equatable {
    let url: URL
    let relativePath: String
    let didCreate: Bool
}

/// Errors raised when a source Markdown link cannot be safely opened or lazily created.
enum FocalSourceLinkError: LocalizedError, Equatable {
    case icloudDownloading(String)
    case pathEscape(String)
    case missingSourceFile(String)
    case vaultUnavailable

    var errorDescription: String? {
        switch self {
        case .icloudDownloading(let path):
            return "原文正在从 iCloud 下载：\(path)，请稍候重试（未重复创建空文件）。"
        case .pathEscape(let path):
            return "已拦截越界路径：\(path)"
        case .missingSourceFile(let path):
            return "原文文件不存在：\(path)（已保护未自动覆盖创建）。"
        case .vaultUnavailable:
            return "当前未打开有效仓库目录。"
        }
    }
}

/// Bridges `FocalPathResolver`, `PathBookmarkSidecarStore`, and `ExternalEditorLauncher`
/// into `MTableMacWorkbench.CustomOpenHandlers`, `.filePath` popovers, and the `VellumLite` drawer.
@MainActor
final class FocalEntityPopoverBridge {
    static let shared = FocalEntityPopoverBridge()

    let bookmarkStore: PathBookmarkSidecarStore
    let prefs: SourceEditorPreferencesStore
    let drawerController: FocalSourceDrawerSessionController

    private var activePopover: NSPopover?
    private var drawerWindow: NSWindow?
    private var idIndexCache: [String: FocalIDPrefixIndex] = [:]

    init(
        bookmarkStore: PathBookmarkSidecarStore = PathBookmarkSidecarStore(
            locationPolicy: FocalMTableSchemaBootstrap.defaultSidecarPolicy()
        ),
        prefs: SourceEditorPreferencesStore = .shared,
        drawerController: FocalSourceDrawerSessionController? = nil
    ) {
        self.bookmarkStore = bookmarkStore
        self.prefs = prefs
        self.drawerController = drawerController ?? FocalSourceDrawerSessionController(prefs: prefs)
    }

    // MARK: - Path Resolution & Bookmark Sidecar

    func idIndex(for vaultRootURL: URL) -> FocalIDPrefixIndex {
        let key = vaultRootURL.standardizedFileURL.path
        if let cached = idIndexCache[key] { return cached }
        let built = FocalIDPrefixIndex.build(vaultRootURL: vaultRootURL)
        idIndexCache[key] = built
        return built
    }

    func invalidateIDIndex(for vaultRootURL: URL? = nil) {
        if let vaultRootURL { idIndexCache.removeValue(forKey: vaultRootURL.standardizedFileURL.path) }
        else { idIndexCache.removeAll() }
    }

    func resolveFilePath(_ rawPath: String, recordID: String?, vaultRootURL: URL) -> FocalPathResolutionResult {
        FocalPathResolver.resolve(rawPath, recordID: recordID, vaultRootURL: vaultRootURL, idIndex: idIndex(for: vaultRootURL))
    }

    /// Persists macOS Security-Scoped Bookmarks outside `.mtable` during user Finder drops.
    @discardableResult
    func storeBookmarks(for urls: [URL]) -> Int {
        urls.reduce(0) { count, url in count + (((try? bookmarkStore.storeBookmark(for: url)) != nil) ? 1 : 0) }
    }

    // MARK: - CustomOpenHandlers Assembly

    func makeCustomOpenHandlers(
        vaultRootURL: URL?,
        recordID: String? = nil,
        anchorWindow: NSWindow? = nil,
        appLocator: @escaping ExternalEditorLauncher.AppLocator = { ExternalEditorLauncher.locateApplicationURL(tool: $0, customAppPath: $1) },
        onOpenInVellumLite: (@MainActor @Sendable (URL) -> Void)? = nil
    ) -> CustomOpenHandlers {
        let baseOpen: @MainActor @Sendable (URL) -> Void = onOpenInVellumLite ?? { [weak self] url in
            self?.openSourceDrawer(fileURL: url, banner: nil, anchorWindow: anchorWindow)
        }
        let dispatch: @MainActor (FocalSourceOpenMode, URL) -> CustomOpenActionResult? = { [weak self] mode, incomingURL in
            guard let self else { return nil }
            let targetURL = self.resolveTargetURL(incomingURL, recordID: recordID, vaultRootURL: vaultRootURL)
            let scoped: CustomOpenActionResult? = try? self.bookmarkStore.withSecurityScopedAccess(
                for: targetURL.path, packageParentURL: vaultRootURL
            ) { scopedURL, _ in
                self.launchWithMode(mode, fileURL: scopedURL, appLocator: appLocator, onOpenInVellumLite: baseOpen)
            }
            return scoped ?? self.launchWithMode(mode, fileURL: targetURL, appLocator: appLocator, onOpenInVellumLite: baseOpen)
        }
        let defaults = ExternalEditorLauncher.makeCustomOpenHandlers(prefs: prefs, onOpenInVellumLite: baseOpen)
        return CustomOpenHandlers(
            openInHost: { url, _ in dispatch(.vellumLite, url) },
            openInHostTitle: defaults.openInHostTitle,
            openWithDefaultApp: { url, _ in dispatch(.systemDefault, url) },
            openWithTool: { url, _ in dispatch(.externalTool, url) },
            openWithToolTitle: defaults.openWithToolTitle
        )
    }

    private func resolveTargetURL(_ incomingURL: URL, recordID: String?, vaultRootURL: URL?) -> URL {
        guard let vaultRootURL else { return incomingURL.standardizedFileURL }
        return resolveFilePath(incomingURL.path, recordID: recordID, vaultRootURL: vaultRootURL).resolvedURL ?? incomingURL.standardizedFileURL
    }

    private func launchWithMode(
        _ mode: FocalSourceOpenMode,
        fileURL: URL,
        appLocator: ExternalEditorLauncher.AppLocator,
        onOpenInVellumLite: @escaping @MainActor @Sendable (URL) -> Void
    ) -> CustomOpenActionResult {
        let result = ExternalEditorLauncher.launch(fileURL: fileURL, mode: mode, prefs: prefs, appLocator: appLocator, onOpenInVellumLite: onOpenInVellumLite)
        if result.isWarning { drawerController.setStatus(result.message, isWarning: true) }
        return result
    }

    // MARK: - Popover & Drawer Presentation

    func presentFilePathPopover(
        initialRaw: String,
        recordID: String?,
        vaultRootURL: URL?,
        relativeTo anchorRect: NSRect,
        of positioningView: NSView,
        onCommit: @escaping @MainActor (String?) -> Void
    ) {
        activePopover?.performClose(nil)
        let handlers = makeCustomOpenHandlers(vaultRootURL: vaultRootURL, recordID: recordID, anchorWindow: positioningView.window)
        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = true
        popover.contentViewController = WorkspaceFilePathActionPopover(
            initialRaw: initialRaw, packageParentURL: vaultRootURL, bookmarkStore: bookmarkStore,
            customOpenHandlers: handlers,
            onCommit: { [weak popover] updated in
                popover?.performClose(nil)
                Task { @MainActor in onCommit(updated) }
            }
        )
        popover.show(relativeTo: anchorRect, of: positioningView, preferredEdge: .maxY)
        activePopover = popover
    }

    func openSourceDrawer(fileURL: URL, banner: CustomOpenActionResult? = nil, anchorWindow: NSWindow? = nil) {
        drawerController.load(fileURL: fileURL, banner: banner)
        let window = ensureDrawerWindow()
        window.title = fileURL.lastPathComponent
        if let anchorWindow, !window.isVisible {
            let f = anchorWindow.frame, s = window.frame.size
            window.setFrameOrigin(NSPoint(x: max(20, f.maxX - s.width - 16), y: max(20, f.midY - s.height / 2)))
        }
        window.makeKeyAndOrderFront(nil)
    }

    func closeSourceDrawer() { drawerWindow?.orderOut(nil) }

    private func ensureDrawerWindow() -> NSWindow {
        if let drawerWindow { return drawerWindow }
        let rootView = FocalSourceDrawerView(controller: drawerController, prefs: prefs) { [weak self] in self?.closeSourceDrawer() }
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 620, height: 680),
            styleMask: [.titled, .closable, .resizable, .utilityWindow], backing: .buffered, defer: false
        )
        panel.isReleasedWhenClosed = false
        panel.minSize = NSSize(width: 440, height: 400)
        panel.contentViewController = NSHostingController(rootView: rootView)
        drawerWindow = panel
        return panel
    }

    // MARK: - Lazy Source Markdown Creation (`col_source_md`)

    /// Resolves an existing source `.md` link or lazily materializes a new v3 `.md` file
    /// under `inbox/` ONLY when the user explicitly clicks `col_source_md` on a lightweight todo.
    static func ensureSourceMarkdown(
        existingRawPath: String, uid: String, title: String, status: String,
        vaultRootURL: URL, idIndex: FocalIDPrefixIndex? = nil, fileManager: FileManager = .default
    ) throws -> FocalLazySourceMarkdownResult {
        let trimmed = existingRawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            let resolved = FocalPathResolver.resolve(trimmed, recordID: uid, vaultRootURL: vaultRootURL, idIndex: idIndex, fileManager: fileManager)
            switch resolved {
            case .resolved(let url, _, let pending):
                return FocalLazySourceMarkdownResult(url: url, relativePath: pending ?? trimmed, didCreate: false)
            case .icloudDownloading: throw FocalSourceLinkError.icloudDownloading(trimmed)
            case .rejectedPathEscape: throw FocalSourceLinkError.pathEscape(trimmed)
            case .missing: throw FocalSourceLinkError.missingSourceFile(trimmed)
            case .empty: break
            }
        }
        let inboxURL = vaultRootURL.standardizedFileURL.appendingPathComponent("inbox", isDirectory: true)
        try fileManager.createDirectory(at: inboxURL, withIntermediateDirectories: true)
        let safeID = sanitizedFileStem(uid.isEmpty ? "task" : uid, maxLength: 40)
        let safeTitle = sanitizedFileStem(title, maxLength: 32)
        let baseName = safeTitle.isEmpty ? safeID : "\(safeID)-\(safeTitle)"
        var fileURL = inboxURL.appendingPathComponent("\(baseName).md"), suffix = 2
        while fileManager.fileExists(atPath: fileURL.path) {
            fileURL = inboxURL.appendingPathComponent("\(baseName)-\(suffix).md"); suffix += 1
        }
        try Data(renderInitialMarkdown(uid: uid, title: title, status: status).utf8).write(to: fileURL, options: .atomic)
        if !uid.isEmpty { idIndex?.register(id: uid, url: fileURL) }
        return FocalLazySourceMarkdownResult(url: fileURL, relativePath: "inbox/\(fileURL.lastPathComponent)", didCreate: true)
    }

    private static func renderInitialMarkdown(uid: String, title: String, status: String) -> String {
        let cleanStatus = status.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "todo" : status
        let idLine = uid.isEmpty ? "" : "id: \(yamlQuoted(uid))\n"
        return "---\ntask: Y\nschema_v: 3\n\(idLine)title: \(yamlQuoted(title))\nstatus: \(yamlQuoted(cleanStatus))\n---\n\n# \(title)\n"
    }

    private static func yamlQuoted(_ value: String) -> String {
        "\"\(value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"").replacingOccurrences(of: "\n", with: " "))\""
    }

    private static func sanitizedFileStem(_ raw: String, maxLength: Int) -> String {
        let forbidden = CharacterSet(charactersIn: "/\\:?%*|\"<>\n\r\t")
        let joined = raw.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: forbidden).joined(separator: "-")
        return String(joined.replacingOccurrences(of: " ", with: "-").split(separator: "-", omittingEmptySubsequences: true).joined(separator: "-").prefix(maxLength))
    }
}
#endif
