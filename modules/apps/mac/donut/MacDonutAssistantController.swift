#if os(macOS)
import Combine
import Foundation
import FocalCore
import DonutKit

/// Coordinates macOS Donut drawer & command orb state, context capture, multi-turn streaming chat, and undoable apply.
@MainActor
final class MacDonutAssistantController: ObservableObject {
    private static let writebackSkillIDs: Set<String> = ["focal.task-breakdown", "focal.title-polish"]
    private static let maxHistoryMessages = 12

    @Published var isDrawerPresented = false
    @Published var isOrbPresented = false
    @Published var selectedSlot: DonutSlot
    @Published var selectedModelRef: DonutModelRef?
    @Published var selectedThinkingEffort: DonutThinkingEffort
    @Published var promptText = ""
    @Published var orbPromptText = ""
    @Published var orbState: DonutOrbState = .idle
    @Published var privacy: DonutPrivacyLevel = .standard
    @Published var capturedSelection = ""
    @Published var capturedAnchorID: String?
    @Published var contextBadge: DonutDrawerContextBadge?
    @Published var messages: [DonutDrawerMessage] = []
    @Published var isStreaming = false
    @Published var statusMessage: String?
    @Published var errorMessage: String?

    private weak var coordinator: AppCoordinator?
    private let store: FocalDonutStore
    private let hostAdapter: FocalDonutHostAdapter
    private var streamTask: Task<Void, Never>?
    private var activeAssistantID: UUID?

    init(coordinator: AppCoordinator, store: FocalDonutStore = .shared) {
        self.coordinator = coordinator
        self.store = store
        self.hostAdapter = FocalDonutHostAdapter(coordinator: coordinator)
        self.selectedSlot = store.embeddedConfig.defaultSlot
        self.selectedModelRef = store.selectedModelRef
        self.selectedThinkingEffort = store.selectedThinkingEffort
    }

    var orbConfiguration: DonutCommandOrbConfiguration {
        DonutCommandOrbConfiguration(
            state: orbState, slot: selectedSlot, privacy: privacy,
            promptPlaceholder: "输入指令或选择技能（拆解任务 / 润色标题）…",
            quickSkills: store.skills.filter { $0.applies(to: .focal) }
        )
    }

    func toggleDrawer() {
        isDrawerPresented.toggle()
        if isDrawerPresented { Task { await refreshContext(trigger: .drawer) } }
    }
    func openOrb() {
        isOrbPresented = true
        Task { await refreshContext(trigger: .commandOrb) }
    }
    func selectModel(_ modelRef: DonutModelRef, effort: DonutThinkingEffort?) {
        selectedModelRef = modelRef; store.selectedModelRef = modelRef
        if let effort { selectedThinkingEffort = effort; store.selectedThinkingEffort = effort }
    }

    func refreshContext(trigger: DonutTrigger) async {
        orbState = .capturing
        defer { if !isStreaming { orbState = privacy == .localOnly ? .blocked : .idle } }
        do {
            let envelope = try await hostAdapter.captureContext(for: trigger)
            let selection = envelope.selectionText ?? ""
            let mode = envelope.metadata["mode"]
            let title = envelope.metadata["contextTitle"]
            privacy = envelope.privacy
            capturedSelection = selection
            capturedAnchorID = mode == "patch_task" ? envelope.metadata["anchorID"] : nil
            switch mode {
            case "clip_analysis": contextBadge = DonutDrawerContextBadge(kind: .excerpt, label: title ?? "当前摘录", preview: selection)
            case "patch_task": contextBadge = DonutDrawerContextBadge(kind: .task, label: title ?? "当前任务", preview: selection)
            default: contextBadge = DonutDrawerContextBadge(kind: .global, label: "全局对话", preview: selection)
            }
        } catch { errorMessage = error.localizedDescription }
    }

    func sendPrompt(_ prompt: String, slot: DonutSlot, skill: DonutSkill?, fromOrb: Bool) {
        selectedSlot = slot
        sendPrompt(prompt, modelRef: selectedModelRef ?? store.selectedModelRef, skill: skill, fromOrb: fromOrb)
    }

    func sendPrompt(_ prompt: String, modelRef: DonutModelRef?, skill: DonutSkill?, fromOrb: Bool = false) {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || skill != nil else { return }
        promptText = ""
        if fromOrb { isOrbPresented = false; isDrawerPresented = true; orbPromptText = "" }
        cancelActiveStreamOnly()
        let history = Self.buildHistoryMessages(from: messages)
        let assistantID = UUID()
        messages.append(DonutDrawerMessage(role: .user, content: trimmed.isEmpty ? (skill?.name ?? "") : trimmed))
        messages.append(DonutDrawerMessage(id: assistantID, role: .assistant, content: "", isStreaming: true, originalSelection: capturedSelection))
        activeAssistantID = assistantID; isStreaming = true; errorMessage = nil; statusMessage = nil
        let trigger: DonutTrigger = fromOrb ? .commandOrb : .drawer
        streamTask = Task { [weak self] in
            await self?.executeStreamingChat(assistantID: assistantID, prompt: trimmed, modelRef: modelRef, skill: skill, history: history, trigger: trigger)
        }
    }

    func cancelStreaming() {
        let hadTask = streamTask != nil || isStreaming
        cancelActiveStreamOnly()
        if hadTask { statusMessage = "已停止输出" }
    }

    func clearConversation() {
        cancelActiveStreamOnly(); messages.removeAll(); statusMessage = nil; errorMessage = nil
    }

    func applyProposal(_ proposal: DonutWriteProposal) {
        Task {
            do {
                let receipt = try await hostAdapter.applyProposal(proposal)
                statusMessage = receipt.undoDescription
                if receipt.applied, let idx = messages.firstIndex(where: { $0.proposal == proposal }) { updateMessage(at: idx, clearProposal: true) }
            } catch { errorMessage = error.localizedDescription }
        }
    }

    func discardProposal(for message: DonutDrawerMessage) {
        guard let idx = messages.firstIndex(where: { $0.id == message.id }) else { return }
        updateMessage(at: idx, clearProposal: true); statusMessage = "已丢弃写回建议"
    }

    func convertMessageToTask(_ message: DonutDrawerMessage) {
        let title = (FocalDonutHostAdapter.extractTaskLines(from: message.content).first ?? message.content).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { errorMessage = "消息内容为空，无法转为待办"; return }
        guard let coordinator else { errorMessage = "工作区未就绪"; return }
        Task {
            statusMessage = (await coordinator.createTask(TaskCreateDraft(title: title, projectPath: "inbox")) != nil) ? "已转为 inbox 待办（支持 ⌘Z 撤销）" : nil
            if statusMessage == nil { errorMessage = "转为 inbox 待办失败" }
        }
    }

    private func cancelActiveStreamOnly() {
        streamTask?.cancel(); streamTask = nil
        if let id = activeAssistantID, let idx = messages.firstIndex(where: { $0.id == id }) { updateMessage(at: idx, isStreaming: false) }
        activeAssistantID = nil; isStreaming = false
        orbState = privacy == .localOnly ? .blocked : .idle
    }

    private func executeStreamingChat(assistantID: UUID, prompt: String, modelRef: DonutModelRef?, skill: DonutSkill?, history: [DonutMessage], trigger: DonutTrigger) async {
        await refreshContext(trigger: trigger)
        guard !Task.isCancelled, activeAssistantID == assistantID else { return }
        let effectiveSlot: DonutSlot = privacy == .localOnly ? .local : selectedSlot
        let effort = selectedThinkingEffort
        let isWriteback = skill.map { Self.writebackSkillIDs.contains($0.id) } ?? false
        let isPatch = skill?.id == "focal.title-polish" || capturedAnchorID != nil
        orbState = (effectiveSlot == .reasoning || effort == .high || effort == .extraHigh) ? .reasoning : .streaming

        let system = Self.buildSystemPrompt(skill: skill, contextKind: contextBadge?.kind ?? .global, isWriteback: isWriteback, isPatch: isPatch)
        let reqMessages = [DonutMessage(role: .system, content: system)] + history + [DonutMessage(role: .user, content: Self.buildUserPrompt(prompt: prompt, selection: capturedSelection, skill: skill))]
        let request = DonutChatRequest(
            hostAppID: DonutHostID.focal.rawValue, slot: effectiveSlot, messages: reqMessages, stream: true,
            privacyTags: privacy == .localOnly ? ["private"] : [], localOnly: privacy == .localOnly,
            preferredModel: modelRef ?? selectedModelRef ?? store.selectedModelRef, thinkingEffort: effort
        )

        var content = ""; var reasoning = ""; var modelID: String?; var usage: DonutTokenUsage?
        defer {
            if activeAssistantID == assistantID {
                streamTask = nil; activeAssistantID = nil; isStreaming = false
                orbState = privacy == .localOnly ? .blocked : .idle
            }
        }
        do {
            for try await event in try await store.engine.streamChat(request) {
                if Task.isCancelled { throw CancellationError() }
                switch event {
                case let .reasoningDelta(delta):
                    reasoning += delta; updateAssistant(assistantID, content: content, reasoning: reasoning, modelID: modelID, isStreaming: true)
                case let .textDelta(delta):
                    content += delta; updateAssistant(assistantID, content: content, reasoning: reasoning, modelID: modelID, isStreaming: true)
                case let .usage(tokenUsage): usage = tokenUsage
                case let .completed(resp):
                    modelID = resp.modelID; usage = resp.usage
                    if content.isEmpty && !resp.content.isEmpty { content = resp.content }
                    if reasoning.isEmpty && !resp.reasoningContent.isEmpty { reasoning = resp.reasoningContent }
                case .toolCallDelta: break
                }
            }
            guard activeAssistantID == assistantID else { return }
            let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
            let targetID = isPatch ? capturedAnchorID.map { "patch:\($0)" } : nil
            let proposal = (isWriteback && !trimmed.isEmpty) ? DonutWriteProposal(targetID: targetID, content: trimmed, summary: skill?.name ?? "写回建议") : nil
            updateAssistant(assistantID, content: trimmed, reasoning: reasoning, modelID: modelID, isStreaming: false, proposal: proposal, proposalTitle: proposal?.summary)
            if let modelID {
                let total = (usage?.inputTokens ?? 0) + (usage?.outputTokens ?? 0)
                statusMessage = total > 0 ? "由 \(modelID) 生成 · \(total) tok" : "由 \(modelID) 生成"
            }
        } catch is CancellationError {
            guard activeAssistantID == assistantID else { return }
            updateAssistant(assistantID, content: content, reasoning: reasoning, modelID: modelID, isStreaming: false)
        } catch {
            guard activeAssistantID == assistantID else { return }
            if privacy == .localOnly { orbState = .blocked }
            errorMessage = error.localizedDescription
            updateAssistant(assistantID, content: content.isEmpty ? "请求失败：\(error.localizedDescription)" : content, reasoning: reasoning, modelID: modelID, isError: true, isStreaming: false)
        }
    }

    private func updateAssistant(
        _ id: UUID, content: String, reasoning: String, modelID: String?,
        isError: Bool = false, isStreaming: Bool, proposal: DonutWriteProposal? = nil, proposalTitle: String? = nil
    ) {
        guard let idx = messages.firstIndex(where: { $0.id == id }) else { return }
        messages[idx] = DonutDrawerMessage(
            id: id, role: .assistant, content: content, reasoning: reasoning.isEmpty ? nil : reasoning,
            modelID: modelID, isError: isError, isStreaming: isStreaming,
            proposal: proposal, proposalTitle: proposalTitle, originalSelection: messages[idx].originalSelection
        )
    }

    private func updateMessage(at idx: Int, isStreaming: Bool? = nil, clearProposal: Bool = false) {
        let cur = messages[idx]
        messages[idx] = DonutDrawerMessage(
            id: cur.id, role: cur.role, content: cur.content, reasoning: cur.reasoning,
            modelID: cur.modelID, isError: cur.isError, isStreaming: isStreaming ?? cur.isStreaming,
            proposal: clearProposal ? nil : cur.proposal, proposalTitle: clearProposal ? nil : cur.proposalTitle,
            originalSelection: cur.originalSelection
        )
    }

    private static func buildHistoryMessages(from list: [DonutDrawerMessage]) -> [DonutMessage] {
        list.filter { !$0.isError && !$0.isStreaming && !$0.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .suffix(maxHistoryMessages)
            .map { DonutMessage(role: $0.role, content: $0.content) }
    }

    private static func buildSystemPrompt(skill: DonutSkill?, contextKind: DonutDrawerContextKind, isWriteback: Bool, isPatch: Bool) -> String {
        let base: String
        if isWriteback {
            base = isPatch
                ? "你是 Focal 任务助手。请仅输出修改后的单行任务标题与标签文本，不要包含代码块或多余解释。"
                : "你是 Focal 任务助手。请将结果输出为 Markdown 待办行（每行以 `- [ ] ` 开头），不要包含代码块或多余解释。"
        } else {
            switch contextKind {
            case .excerpt: base = "你是 Focal 阅读与知识助手。请结合当前摘录上下文，用自然、清晰、简洁的中文直接回答或分析用户问题。除非用户明确要求，不要输出 `- [ ] ` 待办格式。"
            case .task: base = "你是 Focal 任务分析助手。请结合当前任务上下文，用自然、清晰、简洁的中文回答用户问题、梳理思路或给出风险建议。不要强行输出 `- [ ] ` 待办格式。"
            case .global: base = "你是 Focal 智能助手。请用自然、清晰、简洁的中文直接回答用户问题。不要强行输出 `- [ ] ` 待办格式。"
            }
        }
        return skill.map { "\(base)\n技能指令：\($0.instructions)" } ?? base
    }

    private static func buildUserPrompt(prompt: String, selection: String, skill: DonutSkill?) -> String {
        var parts: [String] = []
        if !selection.isEmpty { parts.append("上下文内容：\n\(selection)") }
        if !prompt.isEmpty { parts.append("用户要求：\(prompt)") }
        else if let skill { parts.append("请执行技能：\(skill.name)") }
        return parts.joined(separator: "\n\n")
    }
}
#endif
