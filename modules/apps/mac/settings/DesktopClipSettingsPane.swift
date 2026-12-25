#if os(macOS)
import AppKit
import FocalCore
import SwiftUI

/// Grouped native macOS Settings detail pane for the independent Desktop Clip subsystem.
struct DesktopClipSettingsPane: View {
    @ObservedObject var coordinator: AppCoordinator
    @ObservedObject var desktopClip: DesktopClipCoordinator
    @State private var vaultClipSubdirDraft: String = ""

    private var activeVault: VaultDescriptor? {
        coordinator.registeredVaults.first(where: { $0.isDefault }) ?? coordinator.activeVault
    }

    private var activeClipURL: URL? {
        if let vault = activeVault, let target = coordinator.resolvedClipTargetURL(for: vault) {
            return target
        }
        return coordinator.clipVaultLocation?.rootURL
    }

    var body: some View {
        Form {
            Section("触发与划词监听") {
                Toggle("启用全局桌面剪藏热键（⌥⇧S）", isOn: binding(\.macHotkeyEnabled))
                Toggle("划词后显示轻量悬浮剪藏气泡", isOn: binding(\.macSelectionPopoverEnabled))
                LabeledContent("辅助功能权限 (AX)") {
                    HStack(spacing: 8) {
                        Image(systemName: desktopClip.hasAccessibilityPermission
                              ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(desktopClip.hasAccessibilityPermission ? .green : .orange)
                        Text(desktopClip.hasAccessibilityPermission ? "已授权" : "未授权")
                            .foregroundStyle(.secondary)
                        if !desktopClip.hasAccessibilityPermission {
                            Button("请求权限") {
                                desktopClip.requestAccessibilityPermission()
                            }
                        }
                        Button("刷新") {
                            desktopClip.refreshAccessibilityPermission()
                        }
                    }
                }
            }

            Section("保存目录与组织方式") {
                if let vault = activeVault {
                    let targetMount = coordinator.resolvedClipTargetMount(for: vault)
                    LabeledContent("默认 Vault 剪藏位置") {
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(activeClipURL?.path ?? vault.clipSubdirectory)
                                .font(.caption.monospaced())
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Text("默认库：\(vault.name) · 摘录项目：\(vault.clipSubdirectory)（\(targetMount?.name ?? "主目录")）")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    HStack(spacing: 8) {
                        TextField("Vault 剪藏子路径", text: $vaultClipSubdirDraft)
                            .font(.body.monospaced())
                            .onSubmit { applyVaultClipSubdirectory(vault) }
                        Button("应用子路径") { applyVaultClipSubdirectory(vault) }
                            .controlSize(.small)
                            .disabled(VaultDescriptor.normalizeSubdirectory(vaultClipSubdirDraft) == vault.clipSubdirectory)
                    }
                    HStack(spacing: 8) {
                        Button("在 Finder 中打开") { openClipFolderInFinder() }
                        Spacer()
                        Text("切换目标挂载请前往「库与目录」")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    LabeledContent("当前剪藏位置") {
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(coordinator.clipVaultLocation?.displayPath ?? "默认目录")
                                .font(.caption.monospaced())
                                .lineLimit(1)
                                .truncationMode(.middle)
                            if let badge = coordinator.clipVaultLocation?.kind.badgeTitle {
                                Text(badge).font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                    }
                    HStack(spacing: 8) {
                        Button("选择目录…") { chooseCustomFolder() }
                        Button("在 Finder 中打开") { openClipFolderInFinder() }
                        Spacer()
                        Button("恢复默认目录", role: .destructive) {
                            Task {
                                _ = await coordinator.resetClipVaultFolder()
                                await desktopClip.reloadSettings()
                            }
                        }
                    }
                }
                Picker("子目录模式", selection: binding(\.dirMode)) {
                    ForEach(ClipDirectoryMode.allCases, id: \.self) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                TextField("默认子目录名", text: binding(\.subfolderName))
            }

            Section("内容格式与 Focal 后续处理") {
                Picker("默认摘录格式", selection: binding(\.preferredFormat)) {
                    Text("Markdown（自动清洗 AI/代码）").tag(ClipFormatMode.markdown)
                    Text("纯文本").tag(ClipFormatMode.plainText)
                }
                Toggle("使用 Markdown 引用块包裹摘录", isOn: binding(\.quoteExcerpt))
                Toggle("划词单词时自动附带上下文句", isOn: binding(\.includeContext))
                TextField("默认标签（逗号分隔）", text: binding(\.defaultTags))
                Toggle("保存剪藏时同步创建 Focal 收件箱任务", isOn: binding(\.alsoCreateInboxTask))
            }
        }
        .formStyle(.grouped)
        .navigationTitle("桌面剪藏")
        .task {
            vaultClipSubdirDraft = activeVault?.clipSubdirectory ?? VaultDescriptor.defaultClipSubdirectory
            desktopClip.refreshAccessibilityPermission()
            await desktopClip.reloadSettings()
        }
        .onChange(of: activeVault?.clipSubdirectory) { _, next in
            if let next { vaultClipSubdirDraft = next }
        }
    }

    private func applyVaultClipSubdirectory(_ vault: VaultDescriptor) {
        let normalized = VaultDescriptor.normalizeSubdirectory(vaultClipSubdirDraft)
        vaultClipSubdirDraft = normalized
        Task { await coordinator.updateVaultClipSubdirectory(vaultID: vault.id, subdirectory: normalized) }
    }

    private func binding<Value>(_ keyPath: WritableKeyPath<ClipSettings, Value>) -> Binding<Value> {
        Binding(
            get: { desktopClip.settings[keyPath: keyPath] },
            set: { newValue in
                var updated = desktopClip.settings
                updated[keyPath: keyPath] = newValue
                desktopClip.updateSettings(updated)
            }
        )
    }

    private func chooseCustomFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "绑定为 Focal 剪藏目录"
        if panel.runModal() == .OK, let url = panel.url {
            Task {
                _ = await coordinator.bindClipVaultFolder(url)
                await desktopClip.reloadSettings()
            }
        }
    }

    private func openClipFolderInFinder() {
        if let url = activeClipURL {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }
}
#endif
