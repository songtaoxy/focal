import Combine
import Foundation
import FocalCore
import DonutKit
#if os(macOS)
import Security
#endif

/// Focal's standalone DonutKit runtime store using Focal's private UserDefaults & Keychain namespaces.
@MainActor
public final class FocalDonutStore: ObservableObject {
    public static let shared = FocalDonutStore()

    #if os(macOS)
    /// Ad-hoc CLT builds omit TeamIdentifier and trigger blocking SecurityAgent prompts on Keychain access.
    public static let hasDeveloperSignature: Bool = {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return false }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return false }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dict = info as? [String: Any],
              let teamID = dict[kSecCodeInfoTeamIdentifier as String] as? String else { return false }
        return !teamID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }()
    #else
    public static let hasDeveloperSignature: Bool = true
    #endif

    @Published public var providers: [DonutProviderConfig]
    @Published public var slotBindings: [DonutSlot: DonutSlotBinding]
    @Published public var allowLocalForPrivate: Bool {
        didSet { persist() }
    }
    @Published public var embeddedConfig: DonutEmbeddedSettingsConfig {
        didSet { persist() }
    }
    @Published public var instructions: DonutInstructionsConfig {
        didSet { persistInstructions() }
    }
    @Published public var selectedModelRef: DonutModelRef? {
        didSet { persistSelection() }
    }
    @Published public var selectedThinkingEffort: DonutThinkingEffort {
        didSet { persistSelection() }
    }
    @Published public private(set) var isRefreshingModels: Bool = false
    @Published public private(set) var configuredProviderIDs: Set<UUID> = []
    @Published public internal(set) var userSkills: [DonutSkill] = []
    @Published public internal(set) var skills: [DonutSkill] = FocalDonutDefaults.skills
    @Published public internal(set) var skillsStatusMessage: String?

    public let assets: FocalDonutAssets
    public let router: CapabilityRouter
    public let vault: CredentialVault
    public let engine: DonutRuntimeEngine

    private static let selectionDefaultsKey = "com.focal.app.donut.selection.v1"

    private struct PersistedSelection: Codable {
        var selectedModelRef: DonutModelRef?
        var selectedThinkingEffort: DonutThinkingEffort
    }

    private let defaults: UserDefaults
    private let legacyVault: SystemKeychainVault

    public init(
        defaults: UserDefaults = .standard,
        legacyVault: SystemKeychainVault = SystemKeychainVault(),
        storagePaths: DonutHostStoragePaths = DonutHostStoragePaths(hostID: .focal)
    ) {
        self.defaults = defaults
        self.legacyVault = legacyVault
        let assetsInstance = FocalDonutAssets(storagePaths: storagePaths)
        assetsInstance.ensureLayout()
        self.assets = assetsInstance

        let loaded = Self.loadPersistedConfig(from: defaults)
        let loadedSelection = Self.loadPersistedSelection(from: defaults)
        let initialProviders = loaded?.providers ?? FocalDonutDefaults.providers
        let initialBindings = loaded?.decodedSlotBindings() ?? FocalDonutDefaults.slotBindings
        let defaultSkillsPath = storagePaths.userSkillsDirectory.path
        let initialEmbeddedConfig = loaded?.decodedEmbeddedConfig(defaultSkillsDirectoryPath: defaultSkillsPath)
            ?? DonutEmbeddedSettingsConfig(hostID: .focal, skillsDirectoryPath: defaultSkillsPath)
        self.providers = initialProviders
        self.slotBindings = initialBindings
        self.allowLocalForPrivate = loaded?.allowLocalForPrivate ?? false
        self.embeddedConfig = initialEmbeddedConfig
        self.instructions = assetsInstance.loadAndReconcileInstructions()
        self.selectedModelRef = loadedSelection?.selectedModelRef
            ?? initialBindings[initialEmbeddedConfig.defaultSlot]?.primary
        self.selectedThinkingEffort = loadedSelection?.selectedThinkingEffort ?? .medium

        let fallbackURL = Self.defaultVaultFallbackURL()
        let vaultInstance = CredentialVault(
            service: FocalDonutDefaults.vaultService,
            fallbackFileURL: fallbackURL,
            allowKeychain: Self.hasDeveloperSignature
        )
        let routerInstance = CapabilityRouter(providers: initialProviders, bindings: initialBindings)
        self.vault = vaultInstance
        self.router = routerInstance
        self.engine = DonutRuntimeEngine(router: routerInstance, vault: vaultInstance)
        self.reloadSkills()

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
        if providerID == FocalDonutDefaults.deepSeekID, Self.hasDeveloperSignature {
            try? legacyVault.saveSecret(trimmed, for: FocalDonutDefaults.legacyDeepSeekAccount)
        }
        await refreshConfiguredProviders()
    }

    public func deleteAPIKey(for providerID: UUID) async {
        await vault.deleteSecret(for: providerID)
        if providerID == FocalDonutDefaults.deepSeekID, Self.hasDeveloperSignature {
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

    public func refreshAllModels() async {
        guard !isRefreshingModels else { return }
        isRefreshingModels = true
        defer { isRefreshingModels = false }
        var didUpdateAny = false
        for provider in providers {
            guard isProviderConfigured(provider.id) else { continue }
            await router.upsertProvider(provider)
            do {
                let fetched = try await engine.fetchModels(for: provider.id)
                guard !fetched.isEmpty,
                      let idx = providers.firstIndex(where: { $0.id == provider.id }) else {
                    continue
                }
                providers[idx].models = fetched
                await router.upsertProvider(providers[idx])
                didUpdateAny = true
            } catch {
                continue
            }
        }
        if didUpdateAny {
            persist()
        }
    }

    private func bootstrapSecrets() async {
        if Self.hasDeveloperSignature {
            let currentDeepSeek = await vault.getSecret(for: FocalDonutDefaults.deepSeekID).secret
            if (currentDeepSeek?.isEmpty ?? true),
               let legacy = try? legacyVault.loadSecret(for: FocalDonutDefaults.legacyDeepSeekAccount),
               !legacy.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                _ = try? await vault.setSecret(legacy.trimmingCharacters(in: .whitespacesAndNewlines), for: FocalDonutDefaults.deepSeekID)
            }
        }
        await refreshConfiguredProviders()
    }

    private func persistSelection() {
        let payload = PersistedSelection(
            selectedModelRef: selectedModelRef,
            selectedThinkingEffort: selectedThinkingEffort
        )
        if let encoded = try? JSONEncoder().encode(payload) {
            defaults.set(encoded, forKey: Self.selectionDefaultsKey)
        }
    }

    private static func loadPersistedSelection(from defaults: UserDefaults) -> PersistedSelection? {
        guard let data = defaults.data(forKey: selectionDefaultsKey) else { return nil }
        return try? JSONDecoder().decode(PersistedSelection.self, from: data)
    }

    private func persistInstructions() {
        assets.saveInstructions(instructions)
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
