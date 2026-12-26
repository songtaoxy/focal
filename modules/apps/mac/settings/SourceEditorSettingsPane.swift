#if os(macOS)
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import VellumDesign

/// Native macOS grouped Settings pane for source-file open modes, external tools, and `VellumLite`.
/// Follows `apple-native-design`: `.formStyle(.grouped)`, instant apply, zero hand-drawn cards or submit bars.
struct SourceEditorSettingsPane: View {
    @ObservedObject var store: SourceEditorPreferencesStore

    private var selectedStatus: ResolvedExternalApp {
        store.resolvedSelectedTool
    }

    var body: some View {
        Form {
            openModeSection
            externalToolSection
            vellumLiteSection
        }
        .formStyle(.grouped)
        .navigationTitle("原文与外部工具")
    }

    private var openModeSection: some View {
        Section {
            Picker("默认打开方式", selection: $store.defaultOpenMode) {
                ForEach(FocalSourceOpenMode.allCases) { mode in
                    Label(mode.title, systemImage: mode.symbolName).tag(mode)
                }
            }
            .pickerStyle(.radioGroup)
        } header: {
            Text("原文默认打开模式")
        } footer: {
            Text("单击任务行的原文图标优先按此模式打开；当指定的外部工具未安装或已卸载时，将自动平滑降级至内置 VellumLite 打开并提示告警。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var externalToolSection: some View {
        Section("外部编辑器工具") {
            Picker("指定工具", selection: $store.selectedTool) {
                ForEach(FocalExternalEditorTool.allCases) { tool in
                    Text(tool.displayName).tag(tool)
                }
            }

            if store.selectedTool == .custom {
                LabeledContent("应用路径") {
                    HStack(spacing: 8) {
                        Text(store.customToolPath.isEmpty ? "未选择 .app" : store.customToolPath)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Button("选择应用…") {
                            chooseCustomApplication()
                        }
                    }
                }
            }

            LabeledContent("检测状态") {
                HStack(spacing: 6) {
                    Image(systemName: selectedStatus.isInstalled ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(selectedStatus.isInstalled ? .green : .orange)
                    if let url = selectedStatus.appURL {
                        Text("已安装：\(url.path)")
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    } else {
                        Text("未检测到（打开时将降级至内置 VellumLite）")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
            }

            if let appURL = selectedStatus.appURL {
                HStack {
                    Button("在 Finder 中显示 \(selectedStatus.displayName)") {
                        NSWorkspace.shared.activateFileViewerSelecting([appURL])
                    }
                    Spacer()
                }
            }
        }
    }

    private var vellumLiteSection: some View {
        Section("内置 VellumLite 抽屉") {
            Picker("纸张主题", selection: $store.paperThemeID) {
                ForEach(PaperTheme.all) { theme in
                    Text(theme.displayName).tag(theme.id)
                }
            }
            Toggle("自动隐藏并保护顶部 YAML 头", isOn: $store.hideTopYAMLBlock)
            Toggle("编辑正文时自动无损保存", isOn: $store.autoSaveOnEdit)
        }
    }

    private func chooseCustomApplication() {
        let panel = NSOpenPanel()
        panel.title = "选择用于打开原文的 macOS 应用"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.allowedContentTypes = [.applicationBundle]
        if panel.runModal() == .OK, let url = panel.url {
            store.customToolPath = url.path
        }
    }
}
#endif
