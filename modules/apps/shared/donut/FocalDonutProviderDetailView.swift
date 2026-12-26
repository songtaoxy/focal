import SwiftUI
import DonutKit

/// Grouped form detail view for configuring a single Donut provider, API key, privacy toggle, and slot bindings.
struct FocalDonutProviderDetailView: View {
    @ObservedObject var store: FocalDonutStore
    let provider: DonutProviderConfig

    @State private var baseURLText: String = ""
    @State private var primaryModelText: String = ""
    @State private var apiKeyDraft: String = ""
    @State private var hasStoredKey: Bool = false
    @State private var statusBanner: String?

    var body: some View {
        Form {
            Section("服务商端点") {
                LabeledContent("名称", value: provider.name)
                LabeledContent("协议", value: provider.protocolKind.rawValue)
                TextField("Base URL", text: $baseURLText)
                    .autocorrectionDisabled()
                TextField("主模型 ID", text: $primaryModelText)
                    .autocorrectionDisabled()
                Button("保存端点与模型") { Task { await saveEndpoint() } }
            }

            Section("API 密钥（仅存本机 Focal 凭据库）") {
                if provider.isLocalEndpoint {
                    Label("本机回环端点无需 API Key", systemImage: "lock.shield.fill")
                        .foregroundStyle(.secondary)
                } else {
                    HStack {
                        Text("凭据状态")
                        Spacer()
                        Text(hasStoredKey ? "已配置" : "未配置")
                            .foregroundStyle(hasStoredKey ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary))
                    }
                    SecureField("输入 API Key（保存后清空输入框）", text: $apiKeyDraft)
                    HStack {
                        Button("保存密钥") { Task { await saveKey() } }
                            .disabled(apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        if hasStoredKey {
                            Button("清除密钥", role: .destructive) { Task { await removeKey() } }
                        }
                    }
                }
            }

            Section("隐私熔断策略") {
                Toggle("允许 #private 任务路由至本机回环模型 (127.0.0.1)", isOn: $store.allowLocalForPrivate)
                Text("关闭时，含 #private / @local 的任务将被物理阻断，绝不出网。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("能力槽位路由") {
                DonutSettingsLabeledRow("默认能力槽位", subtitle: "宿主业务禁止硬编码模型名称") {
                    Picker("默认槽位", selection: $store.embeddedConfig.defaultSlot) {
                        ForEach(DonutSlot.allCases) { slot in
                            Text(slot.rawValue).tag(slot)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 140)
                }
                DonutSettingsLabeledRow("流式预览节流", subtitle: "隔离宿主 120Hz 编辑器热路径") {
                    Picker("帧率", selection: $store.embeddedConfig.streamThrottleHz) {
                        Text("30 Hz（推荐）").tag(30)
                        Text("20 Hz").tag(20)
                        Text("15 Hz").tag(15)
                    }
                    .labelsHidden()
                    .frame(width: 140)
                }
                ForEach(DonutSlot.allCases) { slot in
                    slotRow(for: slot)
                }
            }

            if let statusBanner {
                Section {
                    Text(statusBanner)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { syncDrafts() }
        .onChange(of: provider.id) { _, _ in syncDrafts() }
    }

    private func slotRow(for slot: DonutSlot) -> some View {
        let current = store.slotBindings[slot]?.primary
        let selectedProviderID = current?.providerID ?? provider.id
        let selectedProvider = store.providers.first { $0.id == selectedProviderID } ?? provider
        let providerBinding = Binding<UUID>(
            get: { selectedProvider.id },
            set: { newID in
                guard let target = store.providers.first(where: { $0.id == newID }) else { return }
                let model = target.models.first?.modelID ?? ""
                Task { await store.setBinding(providerID: newID, modelID: model, for: slot) }
            }
        )
        let modelBinding = Binding<String>(
            get: { current?.modelID ?? selectedProvider.models.first?.modelID ?? "" },
            set: { newModel in
                Task { await store.setBinding(providerID: selectedProvider.id, modelID: newModel, for: slot) }
            }
        )

        return HStack {
            Text(slot.rawValue)
                .font(.system(.body, design: .monospaced))
                .frame(width: 84, alignment: .leading)
            Picker("服务商", selection: providerBinding) {
                ForEach(store.providers) { item in
                    Text(item.name).tag(item.id)
                }
            }
            .labelsHidden()
            if !selectedProvider.models.isEmpty {
                Picker("模型", selection: modelBinding) {
                    ForEach(selectedProvider.models) { model in
                        Text(model.modelID).tag(model.modelID)
                    }
                }
                .labelsHidden()
            }
        }
    }

    private func syncDrafts() {
        baseURLText = provider.baseURL.absoluteString
        primaryModelText = provider.models.first?.modelID ?? ""
        apiKeyDraft = ""
        statusBanner = nil
        Task {
            hasStoredKey = (await store.loadAPIKey(for: provider.id))?.isEmpty == false
        }
    }

    private func saveEndpoint() async {
        guard let url = URL(string: baseURLText.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            statusBanner = "Base URL 格式无效"
            return
        }
        var updated = provider
        updated.baseURL = url
        let modelTrimmed = primaryModelText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !modelTrimmed.isEmpty {
            if updated.models.isEmpty {
                updated.models = [DonutModelDescriptor(modelID: modelTrimmed, displayName: modelTrimmed)]
            } else {
                let first = updated.models[0]
                updated.models[0] = DonutModelDescriptor(
                    modelID: modelTrimmed,
                    displayName: modelTrimmed,
                    supportsReasoning: first.supportsReasoning,
                    supportsVision: first.supportsVision,
                    supportsJSONSchema: first.supportsJSONSchema,
                    supportsTools: first.supportsTools
                )
            }
        }
        await store.updateProvider(updated)
        statusBanner = "已保存 \(updated.name) 端点配置"
    }

    private func saveKey() async {
        do {
            try await store.saveAPIKey(apiKeyDraft, for: provider.id)
            apiKeyDraft = ""
            hasStoredKey = true
            statusBanner = "API Key 已安全保存"
        } catch {
            statusBanner = error.localizedDescription
        }
    }

    private func removeKey() async {
        await store.deleteAPIKey(for: provider.id)
        hasStoredKey = false
        statusBanner = "已清除 API Key"
    }
}
