#if os(macOS)
import AppKit
import Foundation
import MTableKernel
import MTableMacWorkbench
import SwiftUI

/// Three opening modes for Markdown source files (`F06.A`).
enum FocalSourceOpenMode: String, CaseIterable, Identifiable, Sendable {
    case vellumLite
    case systemDefault
    case externalTool

    var id: String { rawValue }

    var title: String {
        switch self {
        case .vellumLite: return "内置 VellumLite 秒开"
        case .systemDefault: return "系统默认应用"
        case .externalTool: return "指定外部工具"
        }
    }

    var shortTitle: String {
        switch self {
        case .vellumLite: return "内置"
        case .systemDefault: return "默认应用"
        case .externalTool: return "外部工具"
        }
    }

    var symbolName: String {
        switch self {
        case .vellumLite: return "doc.text"
        case .systemDefault: return "arrow.up.forward.app"
        case .externalTool: return "macwindow.on.rectangle"
        }
    }
}

/// Supported external Markdown / code editors for `FocalSourceOpenMode.externalTool`.
enum FocalExternalEditorTool: String, CaseIterable, Identifiable, Sendable {
    case vellum
    case obsidian
    case prism
    case cursor
    case custom

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .vellum: return "Vellum.app"
        case .obsidian: return "Obsidian.app"
        case .prism: return "Prism.app"
        case .cursor: return "Cursor.app"
        case .custom: return "自定义应用…"
        }
    }

    var candidateAppNames: [String] {
        switch self {
        case .vellum: return ["Vellum.app"]
        case .obsidian: return ["Obsidian.app"]
        case .prism: return ["Prism.app"]
        case .cursor: return ["Cursor.app"]
        case .custom: return []
        }
    }

    var candidateBundleIdentifiers: [String] {
        switch self {
        case .vellum: return ["com.vellum.app.Vellum", "com.vellum.mac", "com.songtao.vellum"]
        case .obsidian: return ["md.obsidian"]
        case .prism: return ["com.prism.app.Prism", "com.prism.mac", "app.prism"]
        case .cursor: return ["com.todesktop.230313mzl4w4u92"]
        case .custom: return []
        }
    }
}

/// Resolved external editor availability metadata for UI badges and launcher fallback.
struct ResolvedExternalApp: Sendable, Equatable {
    let tool: FocalExternalEditorTool
    let displayName: String
    let appURL: URL?

    var isInstalled: Bool { appURL != nil }
}

/// Persistent instant-apply preferences for the source viewer/editor and external launcher.
@MainActor
final class SourceEditorPreferencesStore: ObservableObject {
    static let shared = SourceEditorPreferencesStore()

    private enum Keys {
        static let openMode = "focal.sourceEditor.openMode"
        static let externalTool = "focal.sourceEditor.externalTool"
        static let customToolPath = "focal.sourceEditor.customToolPath"
        static let paperThemeID = "focal.sourceEditor.paperThemeID"
        static let hideTopYAMLBlock = "focal.sourceEditor.hideTopYAMLBlock"
        static let autoSaveOnEdit = "focal.sourceEditor.autoSaveOnEdit"
    }

    private let defaults: UserDefaults

    @Published var defaultOpenMode: FocalSourceOpenMode {
        didSet { defaults.set(defaultOpenMode.rawValue, forKey: Keys.openMode) }
    }
    @Published var selectedTool: FocalExternalEditorTool {
        didSet { defaults.set(selectedTool.rawValue, forKey: Keys.externalTool) }
    }
    @Published var customToolPath: String {
        didSet { defaults.set(customToolPath, forKey: Keys.customToolPath) }
    }
    @Published var paperThemeID: String {
        didSet { defaults.set(paperThemeID, forKey: Keys.paperThemeID) }
    }
    @Published var hideTopYAMLBlock: Bool {
        didSet { defaults.set(hideTopYAMLBlock, forKey: Keys.hideTopYAMLBlock) }
    }
    @Published var autoSaveOnEdit: Bool {
        didSet { defaults.set(autoSaveOnEdit, forKey: Keys.autoSaveOnEdit) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.defaultOpenMode = FocalSourceOpenMode(rawValue: defaults.string(forKey: Keys.openMode) ?? "") ?? .vellumLite
        self.selectedTool = FocalExternalEditorTool(rawValue: defaults.string(forKey: Keys.externalTool) ?? "") ?? .vellum
        self.customToolPath = defaults.string(forKey: Keys.customToolPath) ?? ""
        self.paperThemeID = defaults.string(forKey: Keys.paperThemeID) ?? "baici"
        if defaults.object(forKey: Keys.hideTopYAMLBlock) == nil {
            self.hideTopYAMLBlock = true
        } else {
            self.hideTopYAMLBlock = defaults.bool(forKey: Keys.hideTopYAMLBlock)
        }
        if defaults.object(forKey: Keys.autoSaveOnEdit) == nil {
            self.autoSaveOnEdit = true
        } else {
            self.autoSaveOnEdit = defaults.bool(forKey: Keys.autoSaveOnEdit)
        }
    }

    var resolvedSelectedTool: ResolvedExternalApp {
        ExternalEditorLauncher.resolveApp(tool: selectedTool, customAppPath: customToolPath)
    }
}

/// Three-mode Markdown source launcher (`VellumLite` / system default / external app)
/// with automatic graceful fallback to built-in `VellumLite` when an external tool is missing.
@MainActor
enum ExternalEditorLauncher {
    typealias AppLocator = (_ tool: FocalExternalEditorTool, _ customAppPath: String) -> URL?

    static func resolveApp(
        tool: FocalExternalEditorTool,
        customAppPath: String = "",
        fileManager: FileManager = .default
    ) -> ResolvedExternalApp {
        let appURL = locateApplicationURL(tool: tool, customAppPath: customAppPath, fileManager: fileManager)
        let customName = customAppPath.isEmpty ? tool.displayName : URL(fileURLWithPath: customAppPath).lastPathComponent
        let label = tool == .custom ? customName : tool.displayName
        return ResolvedExternalApp(tool: tool, displayName: label, appURL: appURL)
    }

    static func locateApplicationURL(
        tool: FocalExternalEditorTool,
        customAppPath: String = "",
        fileManager: FileManager = .default
    ) -> URL? {
        if tool == .custom {
            let trimmed = customAppPath.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, isValidAppBundle(at: URL(fileURLWithPath: trimmed), fileManager: fileManager) else {
                return nil
            }
            return URL(fileURLWithPath: trimmed)
        }

        for bundleID in tool.candidateBundleIdentifiers {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID),
               isValidAppBundle(at: url, fileManager: fileManager) {
                return url
            }
        }

        let searchRoots: [URL] = [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications", isDirectory: true),
        ]
        for root in searchRoots {
            for name in tool.candidateAppNames {
                let candidate = root.appendingPathComponent(name, isDirectory: true)
                if isValidAppBundle(at: candidate, fileManager: fileManager) {
                    return candidate
                }
            }
        }
        return nil
    }

    static func launch(
        fileURL: URL,
        mode: FocalSourceOpenMode? = nil,
        tool: FocalExternalEditorTool? = nil,
        customAppPath: String? = nil,
        prefs: SourceEditorPreferencesStore = .shared,
        appLocator: AppLocator = { locateApplicationURL(tool: $0, customAppPath: $1) },
        onOpenInVellumLite: @escaping @MainActor @Sendable (URL) -> Void
    ) -> CustomOpenActionResult {
        let effectiveMode = mode ?? prefs.defaultOpenMode
        let effectiveTool = tool ?? prefs.selectedTool
        let effectiveCustomPath = customAppPath ?? prefs.customToolPath

        switch effectiveMode {
        case .vellumLite:
            onOpenInVellumLite(fileURL)
            return CustomOpenActionResult(message: "已在内置 VellumLite 中打开")

        case .systemDefault:
            if NSWorkspace.shared.open(fileURL) {
                return CustomOpenActionResult(message: "已调用系统默认应用打开")
            }
            onOpenInVellumLite(fileURL)
            return CustomOpenActionResult(
                message: "系统默认应用无法打开该文件，已平滑降级至内置 VellumLite 打开",
                isWarning: true
            )

        case .externalTool:
            let label = effectiveTool == .custom && !effectiveCustomPath.isEmpty
                ? URL(fileURLWithPath: effectiveCustomPath).lastPathComponent
                : effectiveTool.displayName
            guard let appURL = appLocator(effectiveTool, effectiveCustomPath) else {
                onOpenInVellumLite(fileURL)
                return CustomOpenActionResult(
                    message: "未检测到 \(label)（可能已卸载或移动），已平滑降级至内置 VellumLite 打开",
                    isWarning: true
                )
            }
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            NSWorkspace.shared.open([fileURL], withApplicationAt: appURL, configuration: configuration) { _, error in
                if error != nil {
                    Task { @MainActor in
                        onOpenInVellumLite(fileURL)
                    }
                }
            }
            return CustomOpenActionResult(message: "已调用 \(label) 打开")
        }
    }

    static func makeCustomOpenHandlers(
        prefs: SourceEditorPreferencesStore = .shared,
        onOpenInVellumLite: @escaping @MainActor @Sendable (URL) -> Void
    ) -> CustomOpenHandlers {
        CustomOpenHandlers(
            openInHost: { url, _ in
                launch(fileURL: url, mode: .vellumLite, prefs: prefs, onOpenInVellumLite: onOpenInVellumLite)
            },
            openInHostTitle: "内置 VellumLite 打开",
            openWithDefaultApp: { url, _ in
                launch(fileURL: url, mode: .systemDefault, prefs: prefs, onOpenInVellumLite: onOpenInVellumLite)
            },
            openWithTool: { url, _ in
                launch(fileURL: url, mode: .externalTool, prefs: prefs, onOpenInVellumLite: onOpenInVellumLite)
            },
            openWithToolTitle: "用 \(prefs.selectedTool.displayName) 打开"
        )
    }

    private static func isValidAppBundle(at url: URL, fileManager: FileManager) -> Bool {
        var isDir: ObjCBool = false
        guard url.pathExtension.lowercased() == "app",
              fileManager.fileExists(atPath: url.path, isDirectory: &isDir),
              isDir.boolValue else {
            return false
        }
        return true
    }
}
#endif
