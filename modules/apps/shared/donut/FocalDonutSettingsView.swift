import SwiftUI
import DonutKit

/// Standalone native 4-category AI configuration view for Focal (providers, instructions, skills, privacy/appearance).
public struct FocalDonutSettingsView: View {
    private enum SettingsCategory: String, CaseIterable, Identifiable {
        case providers = "服务商与模型"
        case instructions = "指令与会话"
        case skills = "技能库"
        case privacyAndAppearance = "隐私与外观"

        var id: String { rawValue }

        var symbolName: String {
            switch self {
            case .providers: return "sparkles"
            case .instructions: return "text.alignleft"
            case .skills: return "wand.and.stars"
            case .privacyAndAppearance: return "lock.shield.fill"
            }
        }
    }

    @ObservedObject var store: FocalDonutStore
    @State private var activeCategory: SettingsCategory = .providers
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
            categoryBar
            Divider()
            categoryContent
        }
        #if os(macOS)
        .frame(minWidth: 680, minHeight: 460)
        #endif
    }

    @ViewBuilder
    private var categoryBar: some View {
        #if os(macOS)
        HStack {
            Picker("", selection: $activeCategory) {
                ForEach(SettingsCategory.allCases) { category in
                    Text(category.rawValue).tag(category)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 480)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        #else
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(SettingsCategory.allCases) { category in
                    let isSelected = activeCategory == category
                    Button {
                        activeCategory = category
                    } label: {
                        Label(category.rawValue, systemImage: category.symbolName)
                            .font(.subheadline.weight(isSelected ? .semibold : .regular))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(
                                isSelected ? Color.accentColor.opacity(0.16) : Color.secondary.opacity(0.1),
                                in: Capsule()
                            )
                            .foregroundStyle(isSelected ? Color.accentColor : Color.primary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        #endif
    }

    @ViewBuilder
    private var categoryContent: some View {
        switch activeCategory {
        case .providers:
            providersSplitView
        case .instructions:
            FocalDonutInstructionsSettingsSection(store: store)
        case .skills:
            FocalDonutSkillsSettingsSection(store: store)
        case .privacyAndAppearance:
            FocalDonutPrivacyAppearanceSection(store: store)
        }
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
