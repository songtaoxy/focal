import Foundation
import DonutKit

/// Built-in provider identities, default presets, slot bindings, and Focal skills.
public enum FocalDonutDefaults {
    public static let deepSeekID = UUID(uuidString: "A1000001-F0CA-4D00-8000-000000000001")!
    public static let openAIID = UUID(uuidString: "A1000002-F0CA-4D00-8000-000000000002")!
    public static let anthropicID = UUID(uuidString: "A1000003-F0CA-4D00-8000-000000000003")!
    public static let geminiID = UUID(uuidString: "A1000004-F0CA-4D00-8000-000000000004")!
    public static let localOllamaID = UUID(uuidString: "A1000005-F0CA-4D00-8000-000000000005")!

    public static let userDefaultsKey = "com.focal.app.donut.settings.v1"
    public static let themePresetUserDefaultsKey = "com.focal.app.theme.preset.v1"
    public static let defaultThemePresetRaw = "default"
    public static let bingwuThemePresetRaw = "bingwu"
    public static let supportedAppearances: [DonutAppearanceMode] = [.light, .warm, .dark, .bingwu]
    public static let vaultService = "com.focal.app.donut.vault"
    public static let legacyDeepSeekAccount = "deepseek-api-key"

    /// Resolves the effective Donut appearance from Focal's persisted theme preset and system color scheme.
    public static func resolveAppearance(
        themePresetRaw: String,
        isDark: Bool,
        configured: DonutAppearanceMode
    ) -> DonutAppearanceMode {
        if isDark { return .dark }
        if themePresetRaw == bingwuThemePresetRaw { return .bingwu }
        return supportedAppearances.contains(configured) ? configured : .light
    }

    /// Maps a Focal theme preset selection to the synced Donut appearance mode.
    public static func syncedAppearance(
        forThemePresetRaw raw: String,
        current: DonutAppearanceMode
    ) -> DonutAppearanceMode {
        if raw == bingwuThemePresetRaw { return .bingwu }
        return current == .bingwu ? .light : current
    }

    public static let providers: [DonutProviderConfig] = [
        DonutProviderConfig(
            id: deepSeekID,
            name: "DeepSeek",
            preset: .deepseek,
            protocolKind: .openAICompatible,
            baseURL: URL(string: "https://api.deepseek.com")!,
            authStyle: .bearer,
            models: [
                DonutModelDescriptor(modelID: "deepseek-chat", displayName: "DeepSeek Chat", supportsJSONSchema: true),
                DonutModelDescriptor(modelID: "deepseek-reasoner", displayName: "DeepSeek Reasoner", supportsReasoning: true, supportsJSONSchema: true),
            ],
            isLocalEndpoint: false
        ),
        DonutProviderConfig(
            id: openAIID,
            name: "OpenAI",
            preset: .openAI,
            protocolKind: .openAICompatible,
            baseURL: URL(string: "https://api.openai.com")!,
            authStyle: .bearer,
            models: [
                DonutModelDescriptor(modelID: "gpt-4o-mini", displayName: "GPT-4o mini", supportsVision: true, supportsJSONSchema: true, supportsTools: true),
            ],
            isLocalEndpoint: false
        ),
        DonutProviderConfig(
            id: anthropicID,
            name: "Anthropic",
            preset: .anthropic,
            protocolKind: .anthropic,
            baseURL: URL(string: "https://api.anthropic.com")!,
            authStyle: .header(name: "x-api-key"),
            models: [
                DonutModelDescriptor(modelID: "claude-3-5-haiku-latest", displayName: "Claude 3.5 Haiku", supportsVision: true, supportsJSONSchema: true, supportsTools: true),
            ],
            isLocalEndpoint: false
        ),
        DonutProviderConfig(
            id: geminiID,
            name: "Gemini",
            preset: .gemini,
            protocolKind: .gemini,
            baseURL: URL(string: "https://generativelanguage.googleapis.com")!,
            authStyle: .bearer,
            models: [
                DonutModelDescriptor(modelID: "gemini-2.5-flash", displayName: "Gemini 2.5 Flash", supportsReasoning: true, supportsVision: true, supportsJSONSchema: true, supportsTools: true),
            ],
            isLocalEndpoint: false
        ),
        DonutProviderConfig(
            id: localOllamaID,
            name: "本地 Ollama / MLX",
            preset: .ollama,
            protocolKind: .ollamaNative,
            baseURL: URL(string: "http://127.0.0.1:11434")!,
            authStyle: .none,
            models: [
                DonutModelDescriptor(modelID: "qwen2.5:7b", displayName: "Qwen 2.5 7B (Local)", supportsJSONSchema: true),
            ],
            isLocalEndpoint: true
        ),
    ]

    public static let slotBindings: [DonutSlot: DonutSlotBinding] = [
        .fast: DonutSlotBinding(primary: DonutModelRef(providerID: deepSeekID, modelID: "deepseek-chat")),
        .balanced: DonutSlotBinding(primary: DonutModelRef(providerID: deepSeekID, modelID: "deepseek-chat")),
        .reasoning: DonutSlotBinding(primary: DonutModelRef(providerID: deepSeekID, modelID: "deepseek-reasoner")),
        .vision: DonutSlotBinding(primary: DonutModelRef(providerID: geminiID, modelID: "gemini-2.5-flash")),
        .local: DonutSlotBinding(primary: DonutModelRef(providerID: localOllamaID, modelID: "qwen2.5:7b")),
    ]

    public static let skills: [DonutSkill] = [
        DonutSkill(
            id: "focal.task-breakdown",
            name: "任务拆解",
            description: "将目标拆分为可执行的 Markdown 待办清单",
            preferredSlot: .fast,
            hostScopes: [.focal],
            tags: ["triage", "breakdown"],
            instructions: "将用户提供的目标或选中任务拆解为 3 到 6 条可直接执行的 Markdown 待办行，每行严格以 `- [ ] ` 开头，语言简洁具体，不要输出额外解释。"
        ),
        DonutSkill(
            id: "focal.title-polish",
            name: "标题与标签润色",
            description: "优化任务标题表达并补充合适标签",
            preferredSlot: .balanced,
            hostScopes: [.focal],
            tags: ["polish", "tags"],
            instructions: "润色选中任务的标题，使其动词明确、结果清晰，并保留原意；可按需附加 1~2 个简短 `#标签`，仅返回润色后的任务文本。"
        ),
        DonutSkill(
            id: "focal.today-review",
            name: "今日重点复盘",
            description: "提炼今日高优事项与推进建议",
            preferredSlot: .reasoning,
            hostScopes: [.focal],
            tags: ["review", "focus"],
            instructions: "基于提供的任务或摘录上下文，用简洁自然的中文分析今日 3 个最核心的推进重点、潜在风险与排查建议；直接以自然语言要点输出，不要强制使用 `- [ ] ` 待办格式。"
        ),
    ]

    public static let builtInSkillIDs: Set<String> = Set(skills.map(\.id))

    public static let builtInManualVersion = "1.0.0"

    public static let builtInManual = DonutBuiltInManualDocument(
        content: """
        # Focal 内置使用说明

        你是 **Focal** 待办与收件箱工作区中的 AI 助手。请遵循以下规范协作：

        ## 1. 输出格式
        - 默认输出清晰的结构化 Markdown（层级标题、要点清单、表格与带语言标注的代码块）。
        - 仅在写回技能（如任务拆解、标题润色）或用户显式请求待办列表时，才输出 `- [ ] ` 格式。

        ## 2. 隐私与本地路由
        - 命中 `#private` / `@local` 或开启本地隐私路由时，仅允许调用本地回环模型（`127.0.0.1`），严禁外发敏感任务正文。
        - 不要在回复中猜测或要求用户粘贴完整 API Key。

        ## 3. 资产与技能隔离
        - Focal 的指令配置（`config/instructions.json`）、用户技能（`skills/`）、内置技能快照（`builtin-skills/`）与会话目录（`sessions/`）均隔离在 `DonutHostStoragePaths(hostID: .focal)` 下。
        """,
        version: builtInManualVersion
    )
}

/// Codable snapshot stored in Focal's private `UserDefaults` namespace.
struct FocalDonutPersistedConfig: Codable, Equatable, Sendable {
    var providers: [DonutProviderConfig]
    var slotBindings: [String: DonutSlotBinding]
    var allowLocalForPrivate: Bool
    var defaultSlot: DonutSlot
    var privacy: DonutPrivacyLevel
    var confirmBeforeApply: Bool
    var streamThrottleHz: Int
    var appearance: DonutAppearanceMode
    var triggerAppearance: DonutTriggerAppearanceConfig
    var skillsDirectoryPath: String

    enum CodingKeys: String, CodingKey {
        case providers
        case slotBindings
        case allowLocalForPrivate
        case defaultSlot
        case privacy
        case confirmBeforeApply
        case streamThrottleHz
        case appearance
        case triggerAppearance
        case skillsDirectoryPath
    }

    init(
        providers: [DonutProviderConfig],
        slotBindings: [DonutSlot: DonutSlotBinding],
        allowLocalForPrivate: Bool,
        embeddedConfig: DonutEmbeddedSettingsConfig
    ) {
        self.providers = providers
        self.slotBindings = Dictionary(uniqueKeysWithValues: slotBindings.map { ($0.key.rawValue, $0.value) })
        self.allowLocalForPrivate = allowLocalForPrivate
        self.defaultSlot = embeddedConfig.defaultSlot
        self.privacy = embeddedConfig.privacy
        self.confirmBeforeApply = embeddedConfig.confirmBeforeApply
        self.streamThrottleHz = embeddedConfig.streamThrottleHz
        self.appearance = embeddedConfig.appearance
        self.triggerAppearance = embeddedConfig.triggerAppearance
        self.skillsDirectoryPath = embeddedConfig.skillsDirectoryPath
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let fallbackEmbedded = DonutEmbeddedSettingsConfig(hostID: .focal)
        self.providers = try container.decodeIfPresent([DonutProviderConfig].self, forKey: .providers)
            ?? FocalDonutDefaults.providers
        self.slotBindings = try container.decodeIfPresent([String: DonutSlotBinding].self, forKey: .slotBindings)
            ?? Dictionary(uniqueKeysWithValues: FocalDonutDefaults.slotBindings.map { ($0.key.rawValue, $0.value) })
        self.allowLocalForPrivate = try container.decodeIfPresent(Bool.self, forKey: .allowLocalForPrivate) ?? false
        self.defaultSlot = try container.decodeIfPresent(DonutSlot.self, forKey: .defaultSlot)
            ?? fallbackEmbedded.defaultSlot
        self.privacy = try container.decodeIfPresent(DonutPrivacyLevel.self, forKey: .privacy)
            ?? fallbackEmbedded.privacy
        self.confirmBeforeApply = try container.decodeIfPresent(Bool.self, forKey: .confirmBeforeApply)
            ?? fallbackEmbedded.confirmBeforeApply
        self.streamThrottleHz = try container.decodeIfPresent(Int.self, forKey: .streamThrottleHz)
            ?? fallbackEmbedded.streamThrottleHz
        self.appearance = try container.decodeIfPresent(DonutAppearanceMode.self, forKey: .appearance)
            ?? fallbackEmbedded.appearance
        self.triggerAppearance = try container.decodeIfPresent(DonutTriggerAppearanceConfig.self, forKey: .triggerAppearance)
            ?? fallbackEmbedded.triggerAppearance
        self.skillsDirectoryPath = try container.decodeIfPresent(String.self, forKey: .skillsDirectoryPath)
            ?? fallbackEmbedded.skillsDirectoryPath
    }

    func decodedSlotBindings() -> [DonutSlot: DonutSlotBinding] {
        var result: [DonutSlot: DonutSlotBinding] = [:]
        for (raw, binding) in slotBindings {
            if let slot = DonutSlot(rawValue: raw) {
                result[slot] = binding
            }
        }
        return result.isEmpty ? FocalDonutDefaults.slotBindings : result
    }

    func decodedEmbeddedConfig(defaultSkillsDirectoryPath: String = "") -> DonutEmbeddedSettingsConfig {
        let trimmed = skillsDirectoryPath.trimmingCharacters(in: .whitespacesAndNewlines)
        return DonutEmbeddedSettingsConfig(
            hostID: .focal,
            defaultSlot: defaultSlot,
            privacy: privacy,
            confirmBeforeApply: confirmBeforeApply,
            streamThrottleHz: streamThrottleHz,
            appearance: appearance,
            triggerAppearance: triggerAppearance,
            skillsDirectoryPath: trimmed.isEmpty ? defaultSkillsDirectoryPath : trimmed
        )
    }
}
