import Foundation
import FocalCore
import DonutKit

/// Streaming chat execution, privacy circuit breaker handling, message mutations, and prompt builders.
extension FocalDonutAssistantController {
    func cancelActiveStreamOnly() {
        streamTask?.cancel()
        streamTask = nil
        if let id = activeAssistantID, let idx = messages.firstIndex(where: { $0.id == id }) {
            updateMessage(at: idx, isStreaming: false)
        }
        activeAssistantID = nil
        isStreaming = false
        orbState = privacy == .localOnly ? .blocked : .idle
    }

    func executeStreamingChat(
        userMessageID: UUID,
        assistantID: UUID,
        prompt: String,
        modelRef: DonutModelRef?,
        skill: DonutSkill?,
        history: [DonutMessage],
        trigger: DonutTrigger
    ) async {
        await refreshContext(trigger: trigger)
        guard !Task.isCancelled, activeAssistantID == assistantID else { return }

        let detached = isContextDetached
        let activeSelection = detached ? "" : capturedSelection
        let contextKind: DonutDrawerContextKind = detached ? .global : (contextBadge?.kind ?? .global)
        let basePrivate = !detached && privacy == .localOnly
        let privacyProbeText = detached ? prompt : [activeSelection, prompt].filter { !$0.isEmpty }.joined(separator: "\n")
        let hasMarker = FocalDonutHostAdapter.containsPrivacyMarker(privacyProbeText)
        let requiresLocal = basePrivate || hasMarker

        let effectiveSlot: DonutSlot = requiresLocal ? .local : selectedSlot
        let effort = selectedThinkingEffort
        let isWriteback = Self.isWritebackSkill(skill)
        let isPatch = !detached && (skill?.id == "focal.title-polish" || capturedAnchorID != nil)
        orbState = (effectiveSlot == .reasoning || effort == .high || effort == .extraHigh) ? .reasoning : .streaming

        let writeBackMode = Self.writeBackModeDescription(isWriteback: isWriteback, isPatch: isPatch)
        let contextSummary = Self.contextSummaryDescription(for: contextKind)
        let system = DonutPromptComposer.composeSystemPrompt(
            instructions: store.instructions,
            activeSkill: skill,
            writeBackMode: writeBackMode,
            contextSummary: contextSummary
        )
        let userContent = Self.buildUserPrompt(prompt: prompt, selection: activeSelection, skill: skill)
        let reqMessages = [DonutMessage(role: .system, content: system)] + history + [DonutMessage(role: .user, content: userContent)]
        let requestedModel = modelRef ?? selectedModelRef ?? store.selectedModelRef
        let request = DonutChatRequest(
            hostAppID: DonutHostID.focal.rawValue,
            slot: effectiveSlot,
            messages: reqMessages,
            stream: true,
            privacyTags: requiresLocal ? ["private"] : [],
            localOnly: requiresLocal,
            preferredModel: requiresLocal ? nil : requestedModel,
            thinkingEffort: effort
        )

        var content = ""
        var reasoning = ""
        var modelID: String?
        var usage: DonutTokenUsage?
        var privacyBlocked = false
        defer {
            if activeAssistantID == assistantID {
                streamTask = nil
                activeAssistantID = nil
                isStreaming = false
                orbState = (privacy == .localOnly || privacyBlocked) ? .blocked : .idle
            }
        }
        do {
            if requiresLocal {
                if !store.allowLocalForPrivate {
                    let breaker = FocalCore.PrivacyCircuitBreaker()
                    try breaker.ensureAllowed(
                        text: privacyProbeText,
                        tags: basePrivate ? ["#private"] : [],
                        isPrivate: basePrivate
                    )
                }
                try await DonutAIProviderAdapter.validateLocalSlotEndpoint(router: store.router)
            }
            for try await event in try await store.engine.streamChat(request) {
                if Task.isCancelled { throw CancellationError() }
                switch event {
                case let .reasoningDelta(delta):
                    reasoning += delta
                    updateAssistant(assistantID, content: content, reasoning: reasoning, modelID: modelID, isStreaming: true)
                case let .textDelta(delta):
                    content += delta
                    updateAssistant(assistantID, content: content, reasoning: reasoning, modelID: modelID, isStreaming: true)
                case let .usage(tokenUsage):
                    usage = tokenUsage
                case let .completed(resp):
                    modelID = resp.modelID
                    usage = resp.usage
                    if content.isEmpty && !resp.content.isEmpty { content = resp.content }
                    if reasoning.isEmpty && !resp.reasoningContent.isEmpty { reasoning = resp.reasoningContent }
                case .toolCallDelta:
                    break
                }
            }
            guard activeAssistantID == assistantID else { return }
            let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
            let targetID = isPatch ? capturedAnchorID.map { "patch:\($0)" } : nil
            let proposal = (isWriteback && !trimmed.isEmpty)
                ? DonutWriteProposal(targetID: targetID, content: trimmed, summary: skill?.name ?? "写回建议")
                : nil
            updateAssistant(
                assistantID,
                content: trimmed,
                reasoning: reasoning,
                modelID: modelID,
                isStreaming: false,
                proposal: proposal,
                proposalTitle: proposal?.summary
            )
            if let modelID {
                let total = (usage?.inputTokens ?? 0) + (usage?.outputTokens ?? 0)
                statusMessage = total > 0 ? "由 \(modelID) 生成 · \(total) tok" : "由 \(modelID) 生成"
            }
            let turnMessages = messages.filter { $0.id == userMessageID || $0.id == assistantID }
            await persistSessionMessagesIfNeeded(turnMessages)
        } catch is CancellationError {
            guard activeAssistantID == assistantID else { return }
            updateAssistant(assistantID, content: content, reasoning: reasoning, modelID: modelID, isStreaming: false)
        } catch {
            guard activeAssistantID == assistantID else { return }
            if requiresLocal || error is AIPrivacyError {
                privacyBlocked = true
                orbState = .blocked
            }
            errorMessage = error.localizedDescription
            let fallback = content.isEmpty ? "请求失败：\(error.localizedDescription)" : content
            updateAssistant(assistantID, content: fallback, reasoning: reasoning, modelID: modelID, isError: true, isStreaming: false)
        }
    }

    func updateAssistant(
        _ id: UUID,
        content: String,
        reasoning: String,
        modelID: String?,
        isError: Bool = false,
        isStreaming: Bool,
        proposal: DonutWriteProposal? = nil,
        proposalTitle: String? = nil
    ) {
        guard let idx = messages.firstIndex(where: { $0.id == id }) else { return }
        messages[idx] = DonutDrawerMessage(
            id: id,
            role: .assistant,
            content: content,
            reasoning: reasoning.isEmpty ? nil : reasoning,
            modelID: modelID,
            isError: isError,
            isStreaming: isStreaming,
            proposal: proposal,
            proposalTitle: proposalTitle,
            originalSelection: messages[idx].originalSelection
        )
    }

    func updateMessage(at idx: Int, isStreaming: Bool? = nil, clearProposal: Bool = false) {
        let cur = messages[idx]
        messages[idx] = DonutDrawerMessage(
            id: cur.id,
            role: cur.role,
            content: cur.content,
            reasoning: cur.reasoning,
            modelID: cur.modelID,
            isError: cur.isError,
            isStreaming: isStreaming ?? cur.isStreaming,
            proposal: clearProposal ? nil : cur.proposal,
            proposalTitle: clearProposal ? nil : cur.proposalTitle,
            originalSelection: cur.originalSelection
        )
    }

    static func buildHistoryMessages(from list: [DonutDrawerMessage]) -> [DonutMessage] {
        list.filter { !$0.isError && !$0.isStreaming && !$0.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .suffix(maxHistoryMessages)
            .map { DonutMessage(role: $0.role, content: $0.content) }
    }

    static func isWritebackSkill(_ skill: DonutSkill?) -> Bool {
        guard let skill else { return false }
        if writebackSkillIDs.contains(skill.id) { return true }
        return skill.tags.contains {
            $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "writeback"
        }
    }

    static func writeBackModeDescription(isWriteback: Bool, isPatch: Bool) -> String? {
        guard isWriteback else { return nil }
        return isPatch
            ? "patch_task — 仅输出修改后的单行任务标题与标签文本，不要包含代码块或多余解释。"
            : "create_tasks — 将结果输出为 Markdown 待办行（每行以 `- [ ] ` 开头），不要包含代码块或多余解释。"
    }

    static func contextSummaryDescription(for contextKind: DonutDrawerContextKind) -> String {
        switch contextKind {
        case .excerpt:
            return "当前为摘录分析模式（excerpt）。请结合当前摘录回答或分析，除非用户明确要求，不要输出 `- [ ] ` 待办格式。"
        case .task:
            return "当前为任务分析模式（task）。请结合当前任务梳理思路或给出风险建议，除非进入写回模式，不要强行输出 `- [ ] ` 待办格式。"
        case .global:
            return "当前为全局对话模式（global）。"
        }
    }

    static func buildUserPrompt(prompt: String, selection: String, skill: DonutSkill?) -> String {
        var parts: [String] = []
        if !selection.isEmpty { parts.append("上下文内容：\n\(selection)") }
        if !prompt.isEmpty {
            parts.append("用户要求：\(prompt)")
        } else if let skill {
            parts.append("请执行技能：\(skill.name)")
        }
        return parts.joined(separator: "\n\n")
    }
}
