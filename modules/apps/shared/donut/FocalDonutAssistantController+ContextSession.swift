import Combine
import Foundation
import FocalCore
import DonutKit

/// Manages context detach/restore lifecycle, focus-change auto-restore, and `DonutSessionArchive` persistence.
extension FocalDonutAssistantController {
    public var canRestoreContext: Bool {
        isContextDetached
    }

    public var isEphemeralSession: Bool {
        currentDocumentKey.hasPrefix("extra.")
    }

    public var currentDocumentKey: String {
        if let explicitDocumentKey, !explicitDocumentKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return explicitDocumentKey
        }
        return Self.workspaceDocumentKey(for: coordinator)
    }

    var sessionKeyTag: String {
        "doc:\(currentDocumentKey)"
    }

    /// Detaches the active task/excerpt context so prompts run in global mode until restored or focus changes.
    public func detachContext() {
        if !isContextDetached {
            detachedSelectionSnapshot = capturedSelection.isEmpty ? detachedSelectionSnapshot : capturedSelection
            isContextDetached = true
        }
        capturedSelection = ""
        capturedAnchorID = nil
        privacy = .standard
        contextBadge = DonutDrawerContextBadge(kind: .global, label: "全局对话", preview: "")
        if !isStreaming {
            orbState = .idle
        }
        lastObservedFocusSignature = Self.focusSignature(for: coordinator)
    }

    /// Restores live context capture and triggers a fresh context envelope read.
    public func restoreContext(trigger: DonutTrigger = .drawer) {
        isContextDetached = false
        detachedSelectionSnapshot = nil
        lastObservedFocusSignature = Self.focusSignature(for: coordinator)
        Task { await refreshContext(trigger: trigger) }
    }

    func applyInitialDetachedState() {
        isContextDetached = true
        detachedSelectionSnapshot = nil
        capturedSelection = ""
        capturedAnchorID = nil
        privacy = .standard
        contextBadge = DonutDrawerContextBadge(kind: .global, label: "全局对话", preview: "")
    }

    func setupFocusObservation() {
        cancellables.removeAll()
        guard let coordinator else { return }
        lastObservedFocusSignature = Self.focusSignature(for: coordinator)
        lastObservedWorkspaceKey = Self.workspaceDocumentKey(for: coordinator)

        let focusChanged = Publishers.Merge4(
            coordinator.$isClipVaultSelected.map { _ in () },
            coordinator.$selectedClipVaultItem.map { _ in () },
            coordinator.$editingTaskAnchor.map { _ in () },
            coordinator.$highlightedTaskAnchor.map { _ in () }
        )
        focusChanged
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.handleFocusEntityChange()
            }
            .store(in: &cancellables)

        coordinator.$activeSpace
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.handleWorkspaceChange()
            }
            .store(in: &cancellables)
    }

    func handleFocusEntityChange() {
        let next = Self.focusSignature(for: coordinator)
        guard next != lastObservedFocusSignature else { return }
        lastObservedFocusSignature = next
        if isContextDetached, next != nil {
            restoreContext(trigger: .drawer)
        }
    }

    func handleWorkspaceChange() {
        let nextWorkspace = Self.workspaceDocumentKey(for: coordinator)
        guard nextWorkspace != lastObservedWorkspaceKey else { return }
        lastObservedWorkspaceKey = nextWorkspace
        guard explicitDocumentKey == nil else { return }
        resetSessionMemory()
        if isDrawerPresented {
            Task { await handleDrawerOpened() }
        }
    }

    func handleDrawerOpened() async {
        let policy = store.instructions.sessionContinuity
        switch policy {
        case .newSessionOnOpen:
            if !isStreaming {
                resetSessionMemory()
            }
        case .continuePreviousSession:
            await restoreLatestSessionIfNeeded()
        }
    }

    func resetSessionMemory() {
        cancelActiveStreamOnly()
        activeSessionID = nil
        persistedMessageIDs.removeAll()
        messages.removeAll()
        statusMessage = nil
        errorMessage = nil
    }

    /// Loads the latest archived conversation for the current workspace/document key unless ephemeral.
    public func restoreLatestSessionIfNeeded() async {
        guard !isEphemeralSession, messages.isEmpty, !isStreaming else { return }
        do {
            let headers = try await sessionArchive.listSessions()
            guard let target = headers.first(where: { $0.tags.contains(sessionKeyTag) }) else {
                return
            }
            let snapshot = try await sessionArchive.loadSession(id: target.sessionID)
            guard messages.isEmpty, !isStreaming else { return }
            activeSessionID = snapshot.header.sessionID
            let restored: [DonutDrawerMessage] = snapshot.records.map { record in
                DonutDrawerMessage(
                    id: record.id,
                    role: record.role,
                    content: record.content,
                    reasoning: record.reasoningContent,
                    modelID: record.modelID
                )
            }
            messages = restored
            persistedMessageIDs = Set(restored.map(\.id))
            if snapshot.header.privacy == .localOnly {
                privacy = .localOnly
                orbState = .blocked
            }
        } catch {
            // Keep opening drawer non-fatal if archive read fails.
            errorMessage = "恢复历史会话失败：\(error.localizedDescription)"
        }
    }

    func persistSessionMessagesIfNeeded(_ newMessages: [DonutDrawerMessage]) async {
        guard !isEphemeralSession else { return }
        let pending = newMessages.filter {
            !$0.isError && !$0.isStreaming
                && !persistedMessageIDs.contains($0.id)
                && !$0.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        guard !pending.isEmpty else { return }
        do {
            let sessionID: UUID
            if let existing = activeSessionID {
                sessionID = existing
            } else {
                let firstUser = pending.first(where: { $0.role == .user })?.content ?? "Focal 会话"
                let title = String(firstUser.trimmingCharacters(in: .whitespacesAndNewlines).prefix(32))
                let header = DonutSessionArchiveHeader(
                    title: title.isEmpty ? "Focal 会话" : title,
                    hostID: .focal,
                    privacy: privacy,
                    tags: [sessionKeyTag, "focal"]
                )
                try await sessionArchive.createSession(header)
                activeSessionID = header.sessionID
                sessionID = header.sessionID
            }
            for message in pending {
                let record = DonutSessionRecord(
                    id: message.id,
                    role: message.role,
                    content: message.content,
                    reasoningContent: message.reasoning,
                    modelID: message.modelID,
                    appliedProposalSummary: message.proposalTitle
                )
                try await sessionArchive.appendRecord(record, to: sessionID)
                persistedMessageIDs.insert(message.id)
            }
        } catch {
            // Persistence failure should not discard the rendered assistant reply.
            statusMessage = "会话归档未写入：\(error.localizedDescription)"
        }
    }

    static func workspaceDocumentKey(for coordinator: AppCoordinator?) -> String {
        if let spaceID = coordinator?.activeSpace?.id, !spaceID.isEmpty {
            return "workspace:\(spaceID)"
        }
        return "workspace:default"
    }

    static func focusSignature(for coordinator: AppCoordinator?) -> String? {
        guard let coordinator else { return nil }
        if coordinator.isClipVaultSelected, let item = coordinator.selectedClipVaultItem {
            return "clip:\(item.relativePath)"
        }
        if let anchor = coordinator.editingTaskAnchor ?? coordinator.highlightedTaskAnchor {
            return "task:\(anchor.rawValue)"
        }
        return nil
    }
}
