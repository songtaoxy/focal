import Foundation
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
        assistantID: UUID,
        prompt: String,
        modelRef: DonutModelRef?,
        skill: DonutSkill?,
        history: [DonutMessage],
        trigger: DonutTrigger
    ) async {
        await refreshContext(trigger: trigger)
        guard !Task.isCancelled, activeAssistantID == assistantID else { return }

        let effectiveSlot: DonutSlot = privacy == .localOnly ? .local : selectedSlot
        let effort = selectedThinkingEffort
        let isWriteback = skill.map { Self.writebackSkillIDs.contains($0.id) } ?? false
        let isPatch = skill?.id == "focal.title-polish" || capturedAnchorID != nil
        orbState = (effectiveSlot == .reasoning || effort == .high || effort == .extraHigh) ? .reasoning : .streaming

        let system = Self.buildSystemPrompt(
            skill: skill,
            contextKind: contextBadge?.kind ?? .global,
            isWriteback: isWriteback,
            isPatch: isPatch
        )
        let userContent = Self.buildUserPrompt(prompt: prompt, selection: capturedSelection, skill: skill)
        let reqMessages = [DonutMessage(role: .system, content: system)] + history + [DonutMessage(role: .user, content: userContent)]
        let request = DonutChatRequest(
            hostAppID: DonutHostID.focal.rawValue,
            slot: effectiveSlot,
            messages: reqMessages,
            stream: true,
            privacyTags: privacy == .localOnly ? ["private"] : [],
            localOnly: privacy == .localOnly,
            preferredModel: modelRef ?? selectedModelRef ?? store.selectedModelRef,
            thinkingEffort: effort
        )

        var content = ""
        var reasoning = ""
        var modelID: String?
        var usage: DonutTokenUsage?
        defer {
            if activeAssistantID == assistantID {
                streamTask = nil
                activeAssistantID = nil
                isStreaming = false
                orbState = privacy == .localOnly ? .blocked : .idle
            }
        }
        do {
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
        } catch is CancellationError {
            guard activeAssistantID == assistantID else { return }
            updateAssistant(assistantID, content: content, reasoning: reasoning, modelID: modelID, isStreaming: false)
        } catch {
            guard activeAssistantID == assistantID else { return }
            if privacy == .localOnly { orbState = .blocked }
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

    static func buildSystemPrompt(
        skill: DonutSkill?,
        contextKind: DonutDrawerContextKind,
        isWriteback: Bool,
        isPatch: Bool
    ) -> String {
        let base: String
        if isWriteback {
            base = isPatch
                ? "你是 Focal 任务助手。请仅输出修改后的单行任务标题与标签文本，不要包含代码块或多余解释。"
                : "你是 Focal 任务助手。请将结果输出为 Markdown 待办行（每行以 `- [ ] ` 开头），不要包含代码块或多余解释。"
        } else {
            switch contextKind {
            case .excerpt:
                base = "你是 Focal 阅读与知识助手。请结合当前摘录上下文，用自然、清晰、简洁的中文直接回答或分析用户问题。除非用户明确要求，不要输出 `- [ ] ` 待办格式。"
            case .task:
                base = "你是 Focal 任务分析助手。请结合当前任务上下文，用自然、清晰、简洁的中文回答用户问题、梳理思路或给出风险建议。不要强行输出 `- [ ] ` 待办格式。"
            case .global:
                base = "你是 Focal 智能助手。请用自然、清晰、简洁的中文直接回答用户问题。不要强行输出 `- [ ] ` 待办格式。"
            }
        }
        return skill.map { "\(base)\n技能指令：\($0.instructions)" } ?? base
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
