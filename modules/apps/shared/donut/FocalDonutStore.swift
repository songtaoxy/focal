import Combine
import Foundation
import FocalCore
import DonutKit

/// Focal's standalone DonutKit runtime store using Focal's private UserDefaults & Keychain namespaces.
@MainActor
public final class FocalDonutStore: ObservableObject {
    public static let shared = FocalDonutStore()

    @Published public var providers: [DonutProviderConfig]
    @Published public var slotBindings: [DonutSlot: DonutSlotBinding]
    @Published public var allowLocalForPrivate: Bool {
        didSet { persist() }
    }
    @Published public var embeddedConfig: DonutEmbeddedSettingsConfig {
        didSet { persist() }
    }
    @Published public private(set) var configuredProviderIDs: Set<UUID> = []
    @Published public private(set) var skills: [DonutSkill] = FocalDonutDefaults.skills

    public let router: CapabilityRouter
    public let vault: CredentialVault
    public let engine: DonutRuntimeEngine

    private let defaults: UserDefaults
    private let legacyVault: SystemKeychainVault

    public init(
        defaults: UserDefaults = .standard,
        legacyVault: SystemKeychainVault = SystemKeychainVault()
    ) {
        self.defaults = defaults
        self.legacyVault = legacyVault

        let loaded = Self.loadPersistedConfig(from: defaults)
        let initialProviders = loaded?.providers ?? FocalDonutDefaults.providers
        let initialBindings = loaded?.decodedSlotBindings() ?? FocalDonutDefaults.slotBindings
        self.providers = initialProviders
        self.slotBindings = initialBindings
        self.allowLocalForPrivate = loaded?.allowLocalForPrivate ?? false
        self.embeddedConfig = loaded?.decodedEmbeddedConfig() ?? DonutEmbeddedSettingsConfig(hostID: .focal)

        let fallbackURL = Self.defaultVaultFallbackURL()
        let vaultInstance = CredentialVault(service: FocalDonutDefaults.vaultService, fallbackFileURL: fallbackURL)
        let routerInstance = CapabilityRouter(providers: initialProviders, bindings: initialBindings)
        self.vault = vaultInstance
        self.router = routerInstance
        self.engine = DonutRuntimeEngine(router: routerInstance, vault: vaultInstance)

        Task { [weak self] in
            await self?.bootstrapSecrets()
        }
    }

    public var hasConfiguredRemoteKey: Bool {
        providers.contains { !$0.isLocalEndpoint && configuredProviderIDs.contains($0.id) }
    }

    public func isProviderConfigured(_ providerID: UUID) -> Bool {
        if let provider = providers.first(where: { $0.id == providerID }), provider.isLocalEndpoint {
            return true
        }
        return configuredProviderIDs.contains(providerID)
    }

    public func makeAIProviderPort() -> DonutAIProviderAdapter {
        DonutAIProviderAdapter(engine: engine, allowLocalForPrivate: allowLocalForPrivate)
    }

    public func saveAPIKey(_ rawKey: String, for providerID: UUID) async throws {
        let trimmed = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw KeychainVaultError.emptySecret }
        _ = try await vault.setSecret(trimmed, for: providerID)
        if providerID == FocalDonutDefaults.deepSeekID {
            try? legacyVault.saveSecret(trimmed, for: FocalDonutDefaults.legacyDeepSeekAccount)
        }
        await refreshConfiguredProviders()
    }

    public func deleteAPIKey(for providerID: UUID) async {
        await vault.deleteSecret(for: providerID)
        if providerID == FocalDonutDefaults.deepSeekID {
            try? legacyVault.deleteSecret(for: FocalDonutDefaults.legacyDeepSeekAccount)
        }
        await refreshConfiguredProviders()
    }

    public func loadAPIKey(for providerID: UUID) async -> String? {
        await vault.getSecret(for: providerID).secret
    }

    public func updateProvider(_ config: DonutProviderConfig) async {
        if let idx = providers.firstIndex(where: { $0.id == config.id }) {
            providers[idx] = config
        } else {
            providers.append(config)
        }
        persist()
        await router.upsertProvider(config)
    }

    public func setBinding(providerID: UUID, modelID: String, for slot: DonutSlot) async {
        let binding = DonutSlotBinding(primary: DonutModelRef(providerID: providerID, modelID: modelID))
        slotBindings[slot] = binding
        persist()
        await router.setBinding(binding, for: slot)
    }

    public func refreshConfiguredProviders() async {
        var configured: Set<UUID> = []
        for provider in providers where !provider.isLocalEndpoint {
            let entry = await vault.getSecret(for: provider.id)
            if let secret = entry.secret, !secret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                configured.insert(provider.id)
            }
        }
        configuredProviderIDs = configured
    }

    private func bootstrapSecrets() async {
        let currentDeepSeek = await vault.getSecret(for: FocalDonutDefaults.deepSeekID).secret
        if (currentDeepSeek?.isEmpty ?? true),
           let legacy = try? legacyVault.loadSecret(for: FocalDonutDefaults.legacyDeepSeekAccount),
           !legacy.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            _ = try? await vault.setSecret(legacy.trimmingCharacters(in: .whitespacesAndNewlines), for: FocalDonutDefaults.deepSeekID)
        }
        await refreshConfiguredProviders()
    }

    private func persist() {
        let snapshot = FocalDonutPersistedConfig(
            providers: providers,
            slotBindings: slotBindings,
            allowLocalForPrivate: allowLocalForPrivate,
            embeddedConfig: embeddedConfig
        )
        if let encoded = try? JSONEncoder().encode(snapshot) {
            defaults.set(encoded, forKey: FocalDonutDefaults.userDefaultsKey)
        }
    }

    private static func loadPersistedConfig(from defaults: UserDefaults) -> FocalDonutPersistedConfig? {
        guard let data = defaults.data(forKey: FocalDonutDefaults.userDefaultsKey) else { return nil }
        return try? JSONDecoder().decode(FocalDonutPersistedConfig.self, from: data)
    }

    private static func defaultVaultFallbackURL() -> URL? {
        guard let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        let dir = appSupport.appendingPathComponent("Focal", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("donut-vault.json")
    }
}
