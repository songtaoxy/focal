#if os(macOS)
import Combine
import Foundation
import FocalCore
import DonutKit

/// Coordinates macOS Donut drawer & command orb state, context capture, chat generation, and undoable apply.
@MainActor
final class MacDonutAssistantController: ObservableObject {
    @Published var isDrawerPresented = false
    @Published var isOrbPresented = false
    @Published var selectedSlot: DonutSlot
    @Published var promptText = ""
    @Published var orbPromptText = ""
    @Published var orbState: DonutOrbState = .idle
    @Published var privacy: DonutPrivacyLevel = .standard
    @Published var capturedSelection = ""
    @Published var capturedAnchorID: String?
    @Published var streamingPreview = ""
    @Published var isStreaming = false
    @Published var statusMessage: String?
    @Published var errorMessage: String?

    private let store: FocalDonutStore
    private let hostAdapter: FocalDonutHostAdapter

    init(coordinator: AppCoordinator, store: FocalDonutStore = .shared) {
        self.store = store
        self.hostAdapter = FocalDonutHostAdapter(coordinator: coordinator)
        self.selectedSlot = store.embeddedConfig.defaultSlot
    }

    var orbConfiguration: DonutCommandOrbConfiguration {
        DonutCommandOrbConfiguration(
            state: orbState,
            slot: selectedSlot,
            privacy: privacy,
            promptPlaceholder: "输入指令或选择技能（拆解任务 / 润色标题）…",
            quickSkills: store.skills.filter { $0.applies(to: .focal) }
        )
    }

    func toggleDrawer() {
        isDrawerPresented.toggle()
        if isDrawerPresented {
            Task { await refreshContext(trigger: .drawer) }
        }
    }

    func openOrb() {
        isOrbPresented = true
        Task { await refreshContext(trigger: .commandOrb) }
    }

    func refreshContext(trigger: DonutTrigger) async {
        orbState = .capturing
        defer { if !isStreaming { orbState = privacy == .localOnly ? .blocked : .idle } }
        do {
            let envelope = try await hostAdapter.captureContext(for: trigger)
            privacy = envelope.privacy
            selectedSlot = envelope.preferredSlot
            capturedSelection = envelope.selectionText ?? ""
            capturedAnchorID = envelope.metadata["mode"] == "patch_task" ? envelope.metadata["anchorID"] : nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func sendPrompt(_ prompt: String, slot: DonutSlot, skill: DonutSkill?, fromOrb: Bool) {
        if fromOrb {
            isOrbPresented = false
            isDrawerPresented = true
            orbPromptText = ""
        }
        Task { await executeChat(prompt: prompt, slot: slot, skill: skill, trigger: fromOrb ? .commandOrb : .drawer) }
    }

    func applyProposal(_ proposal: DonutWriteProposal) {
        Task {
            do {
                let targetID = capturedAnchorID.map { "patch:\($0)" }
                let scoped = DonutWriteProposal(targetID: targetID, content: proposal.content, summary: proposal.summary)
                let receipt = try await hostAdapter.applyProposal(scoped)
                statusMessage = receipt.undoDescription
                if receipt.applied { streamingPreview = "" }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func discardPreview() {
        streamingPreview = ""
        statusMessage = "已丢弃生成预览"
    }

    private func executeChat(prompt: String, slot: DonutSlot, skill: DonutSkill?, trigger: DonutTrigger) async {
        await refreshContext(trigger: trigger)
        isStreaming = true
        orbState = slot == .reasoning ? .reasoning : .streaming
        errorMessage = nil
        statusMessage = nil
        defer {
            isStreaming = false
            orbState = privacy == .localOnly ? .blocked : .idle
        }

        let effectiveSlot = privacy == .localOnly ? .local : slot
        let systemPrompt = Self.buildSystemPrompt(skill: skill, isPatch: capturedAnchorID != nil)
        let userContent = Self.buildUserPrompt(prompt: prompt, selection: capturedSelection, skill: skill)
        let request = DonutChatRequest(
            hostAppID: DonutHostID.focal.rawValue,
            slot: effectiveSlot,
            messages: [
                DonutMessage(role: .system, content: systemPrompt),
                DonutMessage(role: .user, content: userContent),
            ],
            privacyTags: privacy == .localOnly ? ["private"] : [],
            localOnly: privacy == .localOnly
        )

        do {
            let response = try await store.engine.chat(request)
            streamingPreview = response.content.trimmingCharacters(in: .whitespacesAndNewlines)
            statusMessage = "由 \(response.modelID) 生成"
        } catch {
            if privacy == .localOnly { orbState = .blocked }
            errorMessage = error.localizedDescription
        }
    }

    private static func buildSystemPrompt(skill: DonutSkill?, isPatch: Bool) -> String {
        let base = isPatch
            ? "你是 Focal 任务助手。请仅输出修改后的单行任务标题与标签文本，不要包含代码块或多余解释。"
            : "你是 Focal 任务助手。请将结果输出为 Markdown 待办行（每行以 `- [ ] ` 开头），不要包含代码块或多余解释。"
        guard let skill else { return base }
        return "\(base)\n技能指令：\(skill.instructions)"
    }

    private static func buildUserPrompt(prompt: String, selection: String, skill: DonutSkill?) -> String {
        var parts: [String] = []
        if !selection.isEmpty { parts.append("上下文任务：\n\(selection)") }
        let cleanPrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanPrompt.isEmpty {
            parts.append("用户要求：\(cleanPrompt)")
        } else if let skill {
            parts.append("请执行技能：\(skill.name)")
        }
        return parts.joined(separator: "\n\n")
    }
}
#endif
