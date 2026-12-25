#if os(macOS)
import AppKit
import FocalCore
import FocalDesign
import SwiftUI

/// Independent floating Desktop Clip editor view (`⌥⇧S` / selection bubble),
/// offering auto-focused thought capture, dual Markdown/Plain buffers, dedup warning,
/// and direct persistence into Focal ClipVault (+ optional Inbox task creation).
struct DesktopClipPanelView: View {
    @ObservedObject var viewModel: DesktopClipViewModel
    let onClose: (_ restorePreviousApp: Bool) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var thoughtFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if !viewModel.hasAccessibilityPermission {
                        accessibilityNoticeBanner
                    }
                    thoughtSection
                    metadataSection
                    excerptSection
                    if !viewModel.contextText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        contextSection
                    }
                    optionsSection
                    if let dup = viewModel.duplicateWarning {
                        duplicateBanner(dup)
                    }
                    if let error = viewModel.errorMessage {
                        statusBanner(error, color: .red, icon: "exclamationmark.triangle.fill")
                    }
                    if let saved = viewModel.savedStatusMessage {
                        savedSuccessBanner(saved)
                    }
                }
                .padding(16)
            }
            Divider()
            footerBar
        }
        .background(FocalColorPalette.surface(for: .tier0, scheme: colorScheme))
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                thoughtFocused = true
            }
        }
    }

    private var headerBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "doc.on.clipboard.fill")
                .foregroundStyle(FocalColorPalette.accent.color)
            Text("桌面剪藏")
                .font(.headline)
            if !viewModel.sourceApp.isEmpty {
                badgePill(viewModel.sourceApp, tint: .secondary)
            }
            badgePill(viewModel.adapterBadgeTitle, tint: FocalColorPalette.accent.color)
            Spacer()
            if !viewModel.targetPathPreview.isEmpty {
                Text(viewModel.targetPathPreview)
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var accessibilityNoticeBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "hand.raised.fill").foregroundStyle(.orange)
            Text("未授予辅助功能权限，部分应用选区与划词气泡将受限。")
                .font(.caption)
            Spacer()
            Button("去授权") { viewModel.requestAccessibilityPermission() }
                .buttonStyle(.bordered).controlSize(.mini)
        }
        .padding(8)
        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private var thoughtSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("感想 / 后续处理备注").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            TextField("记下为什么有价值或下一步行动（⌘↩ 保存）...", text: $viewModel.thought, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(2...4)
                .focused($thoughtFocused)
        }
    }

    private var metadataSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                TextField("标题（留空自动生成）", text: $viewModel.title)
                    .textFieldStyle(.roundedBorder)
                TextField("标签（逗号分隔）", text: $viewModel.tags)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 170)
            }
            HStack(spacing: 8) {
                TextField("来源链接 URL（自动提取）", text: $viewModel.sourceUrl)
                    .textFieldStyle(.roundedBorder)
                TextField("Slug（可选）", text: $viewModel.slugOverride)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 140)
            }
        }
    }

    private var excerptSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("摘录内容").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                Picker("", selection: $viewModel.formatMode) {
                    Text("Markdown").tag(ClipFormatMode.markdown)
                    Text("纯文本").tag(ClipFormatMode.plainText)
                }
                .pickerStyle(.segmented)
                .frame(width: 150)
                .controlSize(.small)
            }
            TextEditor(text: viewModel.activeExcerptBinding)
                .font(.system(.body, design: .monospaced))
                .frame(minHeight: 130, maxHeight: 190)
                .padding(6)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(FocalColorPalette.surface(for: .tier1, scheme: colorScheme))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(FocalColorPalette.subtleBorder.color.opacity(0.7), lineWidth: 0.75)
                )
        }
    }

    private var contextSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle("附带上下文句", isOn: $viewModel.includeContext)
                .toggleStyle(.checkbox).font(.caption)
            if viewModel.includeContext {
                Text(viewModel.contextText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(FocalColorPalette.surface(for: .tier1, scheme: colorScheme),
                                in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
        }
    }

    private var optionsSection: some View {
        HStack(spacing: 14) {
            Picker("目录", selection: $viewModel.dirMode) {
                ForEach(ClipDirectoryMode.allCases, id: \.self) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }
            .labelsHidden().frame(width: 136).controlSize(.small)

            Toggle("引用块", isOn: $viewModel.quoteExcerpt).toggleStyle(.checkbox).font(.caption)
            Toggle("同时加入 Focal 收件箱", isOn: $viewModel.alsoCreateInboxTask).toggleStyle(.checkbox).font(.caption)
            Spacer()
        }
    }

    private func duplicateBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "doc.on.doc.fill").foregroundStyle(.yellow)
            Text(message).font(.caption).lineLimit(2)
            Spacer()
            Button("仍然保存") {
                Task { await viewModel.save(allowDuplicateOverride: true) }
            }
            .buttonStyle(.borderedProminent).controlSize(.mini)
        }
        .padding(8)
        .background(Color.yellow.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func savedSuccessBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            Text(message).font(.caption).lineLimit(2)
            Spacer()
            Button("Finder 定位") { viewModel.revealSavedInFinder() }
                .buttonStyle(.bordered).controlSize(.mini)
            Button("在 Focal 查看") {
                viewModel.openSavedInFocal()
                onClose(false)
            }
            .buttonStyle(.borderedProminent).controlSize(.mini)
        }
        .padding(8)
        .background(Color.green.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func statusBanner(_ text: String, color: Color, icon: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon).foregroundStyle(color)
            Text(text).font(.caption).foregroundStyle(color)
            Spacer()
        }
        .padding(8)
        .background(color.opacity(0.1), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private var footerBar: some View {
        HStack(spacing: 10) {
            Button("关闭 (Esc)") { onClose(true) }
                .buttonStyle(.bordered).controlSize(.regular)

            Button {
                viewModel.copyMarkdownToPasteboard()
            } label: {
                Label("复制 MD", systemImage: "doc.on.doc")
            }
            .buttonStyle(.bordered)
            .keyboardShortcut("c", modifiers: [.command, .shift])

            Spacer()

            Button {
                Task {
                    let ok = await viewModel.save(allowDuplicateOverride: false)
                    if ok && !viewModel.keepOpenAfterSave {
                        try? await Task.sleep(nanoseconds: 650_000_000)
                        onClose(true)
                    }
                }
            } label: {
                if viewModel.isSaving {
                    ProgressView().controlSize(.small)
                } else {
                    Label("保存到 Focal", systemImage: "tray.and.arrow.down.fill")
                }
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.return, modifiers: .command)
            .disabled(viewModel.isSaving)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func badgePill(_ text: String, tint: Color) -> some View {
        Text(text)
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 7).padding(.vertical, 2)
            .foregroundStyle(tint)
            .background(tint.opacity(0.12), in: Capsule())
    }
}
#endif
