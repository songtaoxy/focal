#if os(macOS)
import FocalCore
import SwiftUI

private enum VaultFilterScope: String, CaseIterable, Identifiable {
    case vault
    case global

    var id: String { rawValue }
    var title: String {
        switch self {
        case .vault: return "当前库策略"
        case .global: return "全局默认规则"
        }
    }
}

/// Native grouped macOS Settings pane for global/per-vault directory & file exclusion rules
/// with three-level policy (`inherit` / `extend` / `override`), live regex validation,
/// instant path preview, and automatic background rescan on every edit.
struct VaultFilterSettingsPane: View {
    @ObservedObject var coordinator: AppCoordinator

    @State private var scope: VaultFilterScope = .vault
    @State private var isResetConfirmPresented: Bool = false

    private var activeVault: VaultDescriptor? {
        coordinator.activeVault ?? coordinator.registeredVaults.first
    }

    private var globalConfig: VaultFilterConfig {
        coordinator.vaultFilterConfig
    }

    var body: some View {
        Form {
            Section {
                Picker("配置作用域", selection: $scope) {
                    ForEach(VaultFilterScope.allCases) { item in
                        Text(item.title).tag(item)
                    }
                }
                .pickerStyle(.segmented)
            } footer: {
                Text("规则变更即时保存并在后台触发增量重扫（按 FNV-1a 64 位规则签名自动失效缓存）。")
            }

            if scope == .global || activeVault == nil {
                globalFilterSections
            } else if let vault = activeVault {
                vaultPolicySections(vault: vault)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("排除与正则")
        .confirmationDialog(
            "恢复全局默认排除规则？",
            isPresented: $isResetConfirmPresented,
            titleVisibility: .visible
        ) {
            Button("恢复默认", role: .destructive) {
                Task { await coordinator.updateGlobalVaultFilterConfig(.defaultGlobal) }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将重置忽略目录、忽略文件与自定义正则表达式，并立即重扫当前库。")
        }
        .onAppear {
            if activeVault == nil { scope = .global }
        }
    }

    @ViewBuilder
    private func vaultPolicySections(vault: VaultDescriptor) -> some View {
        let vaultConfig = vault.filterConfig
        let resolvedConfig = vaultConfig.resolved(against: globalConfig)

        Section {
            Picker("过滤策略", selection: modeBinding(vault: vault, vaultConfig: vaultConfig)) {
                Text("继承全局").tag(VaultFilterMode.inherit)
                Text("追加规则").tag(VaultFilterMode.extend)
                Text("独立覆盖").tag(VaultFilterMode.override)
            }
            .pickerStyle(.segmented)
        } header: {
            Text("当前库「\(vault.name)」策略")
        } footer: {
            Text(modeDescription(vaultConfig.mode))
        }

        switch vaultConfig.mode {
        case .inherit:
            inheritSummarySection(resolvedConfig: resolvedConfig)
        case .extend:
            VaultFilterRuleSections(
                config: vaultConfigBinding(vault: vault),
                previewConfig: resolvedConfig,
                headerPrefix: "追加"
            )
        case .override:
            Section {
                HStack {
                    Text("当前库使用独立规则，不受全局默认变更影响。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("从全局复制") {
                        commitVaultConfig(vaultID: vault.id, config: copyConfig(globalConfig, mode: .override))
                    }
                    .controlSize(.small)
                }
            }
            VaultFilterRuleSections(
                config: vaultConfigBinding(vault: vault),
                previewConfig: resolvedConfig,
                headerPrefix: "独立"
            )
        }
    }

    private func inheritSummarySection(resolvedConfig: VaultFilterConfig) -> some View {
        Section("生效规则摘要（继承全局）") {
            LabeledContent("隐藏项") {
                Text(resolvedConfig.skipHiddenItems ? "跳过 . 开头文件与目录" : "保留")
            }
            LabeledContent("忽略目录") { Text("\(resolvedConfig.ignoredDirectories.count) 项").monospacedDigit() }
            LabeledContent("忽略文件") { Text("\(resolvedConfig.ignoredFiles.count) 项").monospacedDigit() }
            LabeledContent("正则规则") {
                Text("目录 \(resolvedConfig.directoryRegexPatterns.count) / 文件 \(resolvedConfig.fileRegexPatterns.count)")
                    .monospacedDigit()
            }
            VaultFilterPreviewBar(config: resolvedConfig)
            Button("编辑全局默认规则") { scope = .global }
        }
    }

    @ViewBuilder
    private var globalFilterSections: some View {
        VaultFilterRuleSections(
            config: Binding(
                get: { globalConfig },
                set: { next in
                    let normalized = copyConfig(next, mode: .override)
                    Task { await coordinator.updateGlobalVaultFilterConfig(normalized) }
                }
            ),
            previewConfig: globalConfig,
            headerPrefix: "全局"
        )
        Section {
            HStack {
                Text("签名：\(globalConfig.signature)")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                Spacer()
                Button("恢复默认规则", role: .destructive) { isResetConfirmPresented = true }
            }
        }
    }

    private func modeBinding(vault: VaultDescriptor, vaultConfig: VaultFilterConfig) -> Binding<VaultFilterMode> {
        Binding(
            get: { vaultConfig.mode },
            set: { nextMode in
                let updated: VaultFilterConfig
                switch nextMode {
                case .inherit:
                    updated = VaultFilterConfig(mode: .inherit, skipHiddenItems: globalConfig.skipHiddenItems)
                case .extend:
                    updated = copyConfig(vaultConfig, mode: .extend)
                case .override:
                    let base = vaultConfig.mode == .inherit ? globalConfig : vaultConfig
                    updated = copyConfig(base, mode: .override)
                }
                commitVaultConfig(vaultID: vault.id, config: updated)
            }
        )
    }

    private func vaultConfigBinding(vault: VaultDescriptor) -> Binding<VaultFilterConfig> {
        Binding(
            get: { activeVault?.id == vault.id ? (activeVault?.filterConfig ?? vault.filterConfig) : vault.filterConfig },
            set: { next in commitVaultConfig(vaultID: vault.id, config: next) }
        )
    }

    private func copyConfig(_ source: VaultFilterConfig, mode: VaultFilterMode) -> VaultFilterConfig {
        VaultFilterConfig(
            mode: mode,
            skipHiddenItems: source.skipHiddenItems,
            ignoredDirectories: source.ignoredDirectories,
            ignoredFiles: source.ignoredFiles,
            directoryRegexPatterns: source.directoryRegexPatterns,
            fileRegexPatterns: source.fileRegexPatterns
        )
    }

    private func commitVaultConfig(vaultID: String, config: VaultFilterConfig) {
        Task { await coordinator.updateVaultFilterConfig(vaultID: vaultID, filterConfig: config) }
    }

    private func modeDescription(_ mode: VaultFilterMode) -> String {
        switch mode {
        case .inherit: return "完全跟随全局默认规则；修改全局规则会自动生效。"
        case .extend: return "保留全局默认规则，并在此基础上追加当前库专属排除项。"
        case .override: return "使用完全独立的规则集，忽略全局默认规则的变化。"
        }
    }
}
#endif
