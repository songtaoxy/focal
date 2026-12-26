import Combine
import Foundation
import FocalCore
import DonutKit

/// Cross-platform Donut assistant state machine coordinating context capture, multi-turn streaming, and undoable apply.
@MainActor
public final class FocalDonutAssistantController: ObservableObject {
    static let writebackSkillIDs: Set<String> = ["focal.task-breakdown", "focal.title-polish"]
    static let maxHistoryMessages = 12

    @Published public var isDrawerPresented = false
    @Published public var isOrbPresented = false
    @Published public var selectedSlot: DonutSlot
    @Published public var selectedModelRef: DonutModelRef?
    @Published public var selectedThinkingEffort: DonutThinkingEffort
    @Published public var promptText = ""
    @Published public var orbPromptText = ""
    @Published public var orbState: DonutOrbState = .idle
    @Published public var privacy: DonutPrivacyLevel = .standard
    @Published public var capturedSelection = ""
    @Published public var capturedAnchorID: String?
    @Published public var isContextDetached = false
    @Published public var detachedSelectionSnapshot: String?
    @Published public var startsWithDetachedContext: Bool
    @Published public var contextBadge: DonutDrawerContextBadge?
    @Published public var messages: [DonutDrawerMessage] = []
    @Published public var isStreaming = false
    @Published public var statusMessage: String?
    @Published public var errorMessage: String?

    weak var coordinator: AppCoordinator?
    let store: FocalDonutStore
    let hostAdapter: FocalDonutHostAdapter
    let explicitDocumentKey: String?
    let sessionArchive: DonutSessionArchive
    var activeSessionID: UUID?
    var persistedMessageIDs: Set<UUID> = []
    var lastObservedFocusSignature: String?
    var lastObservedWorkspaceKey: String?
    var cancellables: Set<AnyCancellable> = []
    var streamTask: Task<Void, Never>?
    var activeAssistantID: UUID?

    public init(
        coordinator: AppCoordinator,
        store: FocalDonutStore = .shared,
        documentKey: String? = nil,
        startsWithDetachedContext: Bool = false,
        sessionArchive: DonutSessionArchive? = nil
    ) {
        self.coordinator = coordinator
        self.store = store
        self.hostAdapter = FocalDonutHostAdapter(coordinator: coordinator)
        self.explicitDocumentKey = documentKey
        self.startsWithDetachedContext = startsWithDetachedContext
        self.sessionArchive = sessionArchive ?? DonutSessionArchive(rootDirectory: store.storagePaths.sessionsDirectory)
        self.selectedSlot = store.embeddedConfig.defaultSlot
        self.selectedModelRef = store.selectedModelRef
        self.selectedThinkingEffort = store.selectedThinkingEffort
        if startsWithDetachedContext {
            applyInitialDetachedState()
        }
        setupFocusObservation()
    }

    public var orbConfiguration: DonutCommandOrbConfiguration {
        DonutCommandOrbConfiguration(
            state: orbState,
            slot: selectedSlot,
            privacy: privacy,
            promptPlaceholder: "输入指令或选择技能（拆解任务 / 润色标题）…",
            quickSkills: store.skills.filter { $0.applies(to: .focal) }
        )
    }

    public func toggleDrawer() {
        setDrawerPresented(!isDrawerPresented)
    }

    public func setDrawerPresented(_ presented: Bool) {
        guard isDrawerPresented != presented else { return }
        isDrawerPresented = presented
        if presented {
            Task {
                await handleDrawerOpened()
                await refreshContext(trigger: .drawer)
            }
        }
    }

    public func openOrb() {
        isOrbPresented = true
        Task { await refreshContext(trigger: .commandOrb) }
    }

    public func selectModel(_ modelRef: DonutModelRef, effort: DonutThinkingEffort?) {
        selectedModelRef = modelRef
        store.selectedModelRef = modelRef
        if let effort {
            selectedThinkingEffort = effort
            store.selectedThinkingEffort = effort
        }
    }

    public func refreshContext(trigger: DonutTrigger) async {
        guard !isContextDetached else { return }
        orbState = .capturing
        defer {
            if !isStreaming {
                orbState = privacy == .localOnly ? .blocked : .idle
            }
        }
        do {
            let envelope = try await hostAdapter.captureContext(for: trigger)
            let selection = envelope.selectionText ?? ""
            let mode = envelope.metadata["mode"]
            let title = envelope.metadata["contextTitle"]
            privacy = envelope.privacy
            capturedSelection = selection
            capturedAnchorID = mode == "patch_task" ? envelope.metadata["anchorID"] : nil
            switch mode {
            case "clip_analysis":
                contextBadge = DonutDrawerContextBadge(kind: .excerpt, label: title ?? "当前摘录", preview: selection)
            case "patch_task":
                contextBadge = DonutDrawerContextBadge(kind: .task, label: title ?? "当前任务", preview: selection)
            default:
                contextBadge = DonutDrawerContextBadge(kind: .global, label: "全局对话", preview: selection)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func sendPrompt(_ prompt: String, slot: DonutSlot, skill: DonutSkill?, fromOrb: Bool) {
        selectedSlot = slot
        sendPrompt(prompt, modelRef: selectedModelRef ?? store.selectedModelRef, skill: skill, fromOrb: fromOrb)
    }

    public func sendPrompt(_ prompt: String, modelRef: DonutModelRef?, skill: DonutSkill?, fromOrb: Bool = false) {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || skill != nil else { return }
        promptText = ""
        if fromOrb {
            isOrbPresented = false
            isDrawerPresented = true
            orbPromptText = ""
        }
        cancelActiveStreamOnly()
        let history = Self.buildHistoryMessages(from: messages)
        let userID = UUID()
        let assistantID = UUID()
        let userContentText = trimmed.isEmpty ? (skill?.name ?? "") : trimmed
        let snapshotSelection = isContextDetached ? "" : capturedSelection
        messages.append(DonutDrawerMessage(id: userID, role: .user, content: userContentText))
        messages.append(DonutDrawerMessage(id: assistantID, role: .assistant, content: "", isStreaming: true, originalSelection: snapshotSelection))
        activeAssistantID = assistantID
        isStreaming = true
        errorMessage = nil
        statusMessage = nil
        let trigger: DonutTrigger = fromOrb ? .commandOrb : .drawer
        streamTask = Task { [weak self] in
            await self?.executeStreamingChat(
                userMessageID: userID,
                assistantID: assistantID,
                prompt: trimmed,
                modelRef: modelRef,
                skill: skill,
                history: history,
                trigger: trigger
            )
        }
    }

    public func cancelStreaming() {
        let hadTask = streamTask != nil || isStreaming
        cancelActiveStreamOnly()
        if hadTask {
            statusMessage = "已停止输出"
        }
    }

    public func clearConversation() {
        resetSessionMemory()
    }

    public func applyProposal(_ proposal: DonutWriteProposal) {
        Task {
            do {
                let receipt = try await hostAdapter.applyProposal(proposal)
                statusMessage = receipt.undoDescription
                if receipt.applied, let idx = messages.firstIndex(where: { $0.proposal == proposal }) {
                    updateMessage(at: idx, clearProposal: true)
                }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    public func discardProposal(for message: DonutDrawerMessage) {
        guard let idx = messages.firstIndex(where: { $0.id == message.id }) else { return }
        updateMessage(at: idx, clearProposal: true)
        statusMessage = "已丢弃写回建议"
    }

    public func convertMessageToTask(_ message: DonutDrawerMessage) {
        let title = (FocalDonutHostAdapter.extractTaskLines(from: message.content).first ?? message.content)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else {
            errorMessage = "消息内容为空，无法转为待办"
            return
        }
        guard let coordinator else {
            errorMessage = "工作区未就绪"
            return
        }
        Task {
            statusMessage = (await coordinator.createTask(TaskCreateDraft(title: title, projectPath: "inbox")) != nil)
                ? "已转为 inbox 待办（支持 ⌘Z 撤销）"
                : nil
            if statusMessage == nil {
                errorMessage = "转为 inbox 待办失败"
            }
        }
    }
}
