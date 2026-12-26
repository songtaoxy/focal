#if os(macOS)
import AppKit
import Foundation
import MTableMacWorkbench
import SwiftUI
import VellumDesign
import VellumKernel
import VellumLite

/// Manages a single Markdown file session backed by `VellumLiteDocumentSession`.
/// Preserves leading YAML frontmatter bytes on save and keeps body Undo/Redo intact on external YAML refreshes.
@MainActor
final class FocalSourceDrawerSessionController: ObservableObject {
    @Published var fileURL: URL?
    @Published var session = VellumLiteDocumentSession(markdown: "", foldPolicy: .hideTopYAMLBlock)
    @Published var isDirty = false
    @Published var statusMessage: String?
    @Published var statusIsWarning = false
    @Published var lastSavedAt: Date?

    private let prefs: SourceEditorPreferencesStore
    private var lastSyncedFrontmatterBytes: [UInt8] = []
    private var lastSyncedHasBOM = false
    private var lastSavedVisibleBytes: [UInt8] = []
    private var autoSaveTask: Task<Void, Never>?

    init(prefs: SourceEditorPreferencesStore = .shared) { self.prefs = prefs }

    var currentFoldPolicy: FrontmatterFoldPolicy { prefs.hideTopYAMLBlock ? .hideTopYAMLBlock : .showAll }
    var currentPaperTheme: PaperTheme { PaperTheme.all.first(where: { $0.id == prefs.paperThemeID }) ?? .baici }
    var hasProtectedFrontmatter: Bool { session.foldPolicy.hidesTopYAMLBlock && session.frontmatterByteCount > 0 }

    func load(fileURL: URL, banner: CustomOpenActionResult? = nil) {
        autoSaveTask?.cancel()
        self.fileURL = fileURL
        do {
            let loaded = VellumLiteDocumentSession(rawFileBytes: Array(try Data(contentsOf: fileURL)), foldPolicy: currentFoldPolicy)
            applyLoadedSession(loaded, status: banner?.message, isWarning: banner?.isWarning ?? false)
        } catch {
            let empty = VellumLiteDocumentSession(markdown: "", foldPolicy: currentFoldPolicy)
            applyLoadedSession(empty, status: "无法读取原文：\(error.localizedDescription)", isWarning: true)
        }
    }

    func applyFoldPolicyFromPreferences() {
        let next = currentFoldPolicy
        if session.foldPolicy != next { session.setFoldPolicy(next) }
    }

    func handleSessionCommit(_ updated: VellumLiteDocumentSession) {
        session = updated
        isDirty = updated.visibleUTF8Bytes != lastSavedVisibleBytes
        if prefs.autoSaveOnEdit && isDirty { scheduleAutoSave() }
    }

    /// Hot-refreshes leading YAML frontmatter bytes from disk without clearing body Undo/Redo history.
    @discardableResult
    func refreshFrontmatterFromDisk() -> Bool {
        guard let fileURL, let diskData = try? Data(contentsOf: fileURL) else { return false }
        return refreshFrontmatter(fromRawDiskBytes: Array(diskData))
    }

    /// Pure testable hot-refresh helper accepting raw file bytes from disk/sync coordinator.
    @discardableResult
    func refreshFrontmatter(fromRawDiskBytes rawDiskBytes: [UInt8]) -> Bool {
        let diskProbe = VellumLiteDocumentSession(rawFileBytes: rawDiskBytes, foldPolicy: .hideTopYAMLBlock)
        let diskFM = diskProbe.frontmatterBytes
        guard diskFM != lastSyncedFrontmatterBytes || diskProbe.hasUTF8BOM != lastSyncedHasBOM else { return false }
        let refreshed = session.refreshFrontmatter(rawFrontmatterBytes: diskFM)
        if refreshed {
            lastSyncedFrontmatterBytes = session.frontmatterBytes
            lastSyncedHasBOM = diskProbe.hasUTF8BOM
            setStatus("已热刷新外部 YAML 头（正文撤销栈已保留）", isWarning: false)
        }
        return refreshed
    }

    /// Writes edited body bytes back to disk while keeping on-disk YAML frontmatter bytes strictly untouched.
    @discardableResult
    func saveBodyPreservingFrontmatter() -> Bool {
        autoSaveTask?.cancel()
        guard let fileURL else { return false }
        do {
            if let diskData = try? Data(contentsOf: fileURL) {
                let diskProbe = VellumLiteDocumentSession(rawFileBytes: Array(diskData), foldPolicy: .hideTopYAMLBlock)
                if diskProbe.frontmatterBytes != lastSyncedFrontmatterBytes {
                    _ = session.refreshFrontmatter(rawFrontmatterBytes: diskProbe.frontmatterBytes)
                    lastSyncedFrontmatterBytes = session.frontmatterBytes
                }
                lastSyncedHasBOM = diskProbe.hasUTF8BOM
            }
            let bom: [UInt8] = lastSyncedHasBOM ? [0xEF, 0xBB, 0xBF] : []
            let body = session.foldPolicy.hidesTopYAMLBlock
                ? (lastSyncedFrontmatterBytes + session.visibleUTF8Bytes)
                : session.sourceBuffer.utf8Bytes
            try Data(bom + body).write(to: fileURL, options: .atomic)
            lastSavedVisibleBytes = session.visibleUTF8Bytes
            lastSavedAt = Date()
            isDirty = false
            setStatus("已无损保存正文（YAML 头未改动）", isWarning: false)
            return true
        } catch {
            setStatus("保存失败：\(error.localizedDescription)", isWarning: true)
            return false
        }
    }

    func setStatus(_ message: String, isWarning: Bool) {
        statusMessage = message
        statusIsWarning = isWarning
    }

    private func applyLoadedSession(_ loaded: VellumLiteDocumentSession, status: String?, isWarning: Bool) {
        session = loaded
        lastSyncedFrontmatterBytes = loaded.frontmatterBytes
        lastSyncedHasBOM = loaded.hasUTF8BOM
        lastSavedVisibleBytes = loaded.visibleUTF8Bytes
        isDirty = false
        statusMessage = status
        statusIsWarning = isWarning
    }

    private func scheduleAutoSave() {
        autoSaveTask?.cancel()
        autoSaveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 450_000_000)
            guard !Task.isCancelled, let self, self.isDirty else { return }
            _ = self.saveBodyPreservingFrontmatter()
        }
    }
}

/// Embedded `VellumLitePaperView` drawer for viewing and editing Markdown bodies without touching YAML headers.
struct FocalSourceDrawerView: View {
    @ObservedObject var controller: FocalSourceDrawerSessionController
    @ObservedObject var prefs: SourceEditorPreferencesStore = .shared
    var onClose: (() -> Void)?

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            if let message = controller.statusMessage, !message.isEmpty {
                statusBanner(message: message, isWarning: controller.statusIsWarning)
            }
            Divider()
            if controller.fileURL != nil {
                VellumLitePaperView(
                    session: $controller.session,
                    theme: controller.currentPaperTheme,
                    typography: .standard,
                    isEditable: true,
                    horizontalPadding: 24,
                    verticalPadding: 20,
                    onCommit: { controller.handleSessionCommit($0) }
                )
            } else {
                ContentUnavailableView(
                    "未选择原文",
                    systemImage: "doc.text",
                    description: Text("单击任务行的原文图标即可在此处以内置 VellumLite 秒开。")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onChange(of: prefs.hideTopYAMLBlock) { _, _ in controller.applyFoldPolicyFromPreferences() }
    }

    private var headerBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "doc.text.fill").foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(controller.fileURL?.lastPathComponent ?? "原文预览")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    if controller.isDirty {
                        Circle().fill(Color.orange).frame(width: 6, height: 6)
                            .accessibilityLabel("有未保存更改")
                    }
                }
                if controller.hasProtectedFrontmatter {
                    Label("YAML 头已隐藏并保护（Undo \(controller.session.undoCount)）", systemImage: "lock.doc")
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Button { _ = controller.refreshFrontmatterFromDisk() } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.borderless)
            .help("从磁盘热刷新 YAML 头（保留正文撤销栈）")
            Button("保存") { _ = controller.saveBodyPreservingFrontmatter() }
                .controlSize(.small)
                .keyboardShortcut("s", modifiers: .command)
                .disabled(controller.fileURL == nil)
            openWithMenu
            if let onClose {
                Button { onClose() } label: {
                    Image(systemName: "xmark").font(.caption.weight(.semibold))
                }
                .buttonStyle(.borderless)
                .help("关闭原文抽屉")
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8).background(.bar)
    }

    private var openWithMenu: some View {
        Menu {
            if let url = controller.fileURL {
                Button("在系统默认应用中打开") {
                    let res = ExternalEditorLauncher.launch(fileURL: url, mode: .systemDefault, prefs: prefs) { _ in }
                    controller.setStatus(res.message, isWarning: res.isWarning)
                }
                Divider()
                ForEach(FocalExternalEditorTool.allCases.filter { $0 != .custom }) { tool in
                    Button("用 \(tool.displayName) 打开") {
                        let res = ExternalEditorLauncher.launch(fileURL: url, mode: .externalTool, tool: tool, prefs: prefs) { _ in }
                        controller.setStatus(res.message, isWarning: res.isWarning)
                    }
                }
                Divider()
                Button("在 Finder 中定位") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            }
        } label: { Image(systemName: "arrow.up.forward.app") }
        .menuStyle(.borderlessButton)
        .frame(width: 24)
        .disabled(controller.fileURL == nil)
        .help("使用其他工具打开")
    }

    private func statusBanner(message: String, isWarning: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: isWarning ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .font(.caption).foregroundStyle(isWarning ? .orange : .green)
            Text(message).font(.caption).lineLimit(2)
            Spacer()
            Button { controller.statusMessage = nil } label: { Image(systemName: "xmark").font(.caption2) }
                .buttonStyle(.borderless)
        }
        .padding(.horizontal, 12).padding(.vertical, 5)
        .background(isWarning ? Color.orange.opacity(0.12) : Color.green.opacity(0.08))
    }
}
#endif
