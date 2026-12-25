import SwiftUI
import DonutKit

/// Standalone AI configuration view allowing Focal users to configure providers, keys, slots, and skills without Donut.app.
public struct FocalDonutSettingsView: View {
    private enum SettingsTab: String, CaseIterable, Identifiable {
        case providers = "服务商与密钥"
        case advanced = "槽位·隐私·技能"

        var id: String { rawValue }
    }

    @ObservedObject var store: FocalDonutStore
    @State private var activeTab: SettingsTab = .providers
    @State private var selectedProviderID: UUID? = FocalDonutDefaults.deepSeekID
    @State private var searchQuery: String = ""

    public init(store: FocalDonutStore = .shared) {
        self.store = store
    }

    private var filteredProviders: [DonutProviderConfig] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return store.providers }
        return store.providers.filter { $0.name.lowercased().contains(q) }
    }

    private var selectedProvider: DonutProviderConfig? {
        if let id = selectedProviderID, let match = store.providers.first(where: { $0.id == id }) {
            return match
        }
        return store.providers.first
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("", selection: $activeTab) {
                    ForEach(SettingsTab.allCases) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 320)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            Divider()

            if activeTab == .providers {
                providersSplitView
            } else {
                DonutEmbeddedSettingsView(config: $store.embeddedConfig, skills: store.skills)
            }
        }
        #if os(macOS)
        .frame(minWidth: 680, minHeight: 460)
        #endif
    }

    private var providersSplitView: some View {
        NavigationSplitView {
            List(filteredProviders, selection: $selectedProviderID) { provider in
                HStack(spacing: 10) {
                    Image(systemName: provider.isLocalEndpoint ? "desktopcomputer" : "sparkles")
                        .foregroundStyle(store.isProviderConfigured(provider.id) ? Color.accentColor : Color.secondary)
                        .frame(width: 22, height: 22)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(provider.name)
                            .font(.body)
                        Text(provider.models.first?.modelID ?? "")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if store.isProviderConfigured(provider.id) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                            .font(.caption)
                    }
                }
                .tag(provider.id)
            }
            .searchable(text: $searchQuery, prompt: "筛选服务商")
            .navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 280)
        } detail: {
            if let provider = selectedProvider {
                FocalDonutProviderDetailView(store: store, provider: provider)
            } else {
                ContentUnavailableView("请选择服务商", systemImage: "sparkles")
            }
        }
    }
}
