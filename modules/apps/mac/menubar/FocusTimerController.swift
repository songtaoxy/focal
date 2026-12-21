#if os(macOS)
import Combine
import FocalCore
import Foundation

/// Tracks an active `[-]` doing task focus timer and persists completion back to Markdown without losing non-target bytes.
@MainActor
public final class FocusTimerController: ObservableObject {
    @Published public private(set) var activeAnchorID: AnchorID?
    @Published public private(set) var activeTaskTitle: String = ""
    @Published public private(set) var isRunning: Bool = false
    @Published public private(set) var elapsedSeconds: Int = 0
    @Published public private(set) var targetDurationSeconds: Int = 25 * 60
    @Published public private(set) var isCompleting: Bool = false
    @Published public private(set) var lastCompletionMessage: String?
    @Published public private(set) var errorMessage: String?

    private var tickTask: Task<Void, Never>?

    public init() {}

    deinit {
        tickTask?.cancel()
    }

    /// Monospaced timer readout (`MM:SS`, expanding to `HH:MM:SS` after one hour).
    public var formattedElapsed: String {
        let hours = elapsedSeconds / 3600
        let minutes = (elapsedSeconds % 3600) / 60
        let seconds = elapsedSeconds % 60
        if hours > 0 {
            return String(format: "%02d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%02d:%02d", minutes, seconds)
    }

    /// Compact readout for the macOS menu bar label.
    public var menuBarReadout: String? {
        guard activeAnchorID != nil else { return nil }
        return formattedElapsed
    }

    /// Returns currently loaded `[-]` doing tasks available for quick timer attachment.
    public func activeDoingTasks(from coordinator: AppCoordinator) -> [TaskNode] {
        (coordinator.snapshot?.tasks ?? []).filter { $0.status == .doing }
    }

    /// Starts (or switches to) a focus timer bound to `anchorID` and schedules a completion notification.
    public func start(
        anchorID: AnchorID,
        title: String,
        coordinator: AppCoordinator,
        targetMinutes: Int = 25
    ) {
        let clampedMinutes = max(1, targetMinutes)
        if activeAnchorID != anchorID {
            elapsedSeconds = 0
        }
        activeAnchorID = anchorID
        activeTaskTitle = title.isEmpty ? "任务 \(anchorID.rawValue)" : title
        targetDurationSeconds = clampedMinutes * 60
        lastCompletionMessage = nil
        errorMessage = nil
        isRunning = true
        restartTickLoop()

        let remaining = max(1, targetDurationSeconds - elapsedSeconds)
        Task { @MainActor [weak coordinator] in
            guard let coordinator else { return }
            await coordinator.startFocusTimer(
                anchorID: anchorID,
                durationSeconds: TimeInterval(remaining),
                title: "专注计时完成：\(self.activeTaskTitle)"
            )
        }
    }

    /// Pauses the tick loop while keeping the active task and elapsed duration intact.
    public func pause() {
        tickTask?.cancel()
        tickTask = nil
        isRunning = false
    }

    /// Resumes a paused timer and reschedules the remaining focus notification.
    public func resume(coordinator: AppCoordinator) {
        guard let anchorID = activeAnchorID, !isRunning else { return }
        isRunning = true
        errorMessage = nil
        restartTickLoop()

        let remaining = max(1, targetDurationSeconds - elapsedSeconds)
        let titleSnapshot = activeTaskTitle
        Task { @MainActor [weak coordinator] in
            guard let coordinator else { return }
            await coordinator.startFocusTimer(
                anchorID: anchorID,
                durationSeconds: TimeInterval(remaining),
                title: "专注计时完成：\(titleSnapshot)"
            )
        }
    }

    /// Stops and clears the active timer without modifying the underlying Markdown task.
    public func reset(coordinator: AppCoordinator) {
        tickTask?.cancel()
        tickTask = nil
        isRunning = false
        elapsedSeconds = 0
        activeAnchorID = nil
        activeTaskTitle = ""
        errorMessage = nil
        Task { @MainActor [weak coordinator] in
            await coordinator?.cancelFocusTimer()
        }
    }

    /// Completes the active task via `RecurrenceCloner` (for `rec:`) or `TaskLinePatch(newStatus: .done, newActualMinutes:)`,
    /// then notifies via `FocalNotificationPayload(category: .focusTimer)`.
    public func complete(coordinator: AppCoordinator) async {
        guard let anchorID = activeAnchorID, !isCompleting else { return }
        pause()
        isCompleting = true
        errorMessage = nil
        defer { isCompleting = false }

        let actualMinutes = max(1, Int((Double(elapsedSeconds) / 60.0).rounded()))
        let titleSnapshot = activeTaskTitle
        let completionDate = Self.todayISOString()

        guard let session = coordinator.activeSession else {
            errorMessage = "当前无活跃仓库，无法写回任务完成状态。"
            return
        }

        do {
            let resultMessage = try await persistCompletion(
                session: session,
                anchorID: anchorID,
                actualMinutes: actualMinutes,
                completionDate: completionDate
            )
            await coordinator.cancelFocusTimer()
            await dispatchCompletionNotification(
                coordinator: coordinator,
                anchorID: anchorID,
                title: titleSnapshot,
                actualMinutes: actualMinutes
            )
            await coordinator.refreshActiveView()
            await coordinator.refreshUndoState()

            lastCompletionMessage = resultMessage
            elapsedSeconds = 0
            activeAnchorID = nil
            activeTaskTitle = ""
        } catch {
            errorMessage = "写回失败：\(error.localizedDescription)"
        }
    }

    private func persistCompletion(
        session: SpaceSession,
        anchorID: AnchorID,
        actualMinutes: Int,
        completionDate: String
    ) async throws -> String {
        guard let task = try await session.store.fetchTask(anchorID: anchorID) else {
            throw SpaceSessionError.taskNotFound(anchorID)
        }
        let safeRel = try AtomicFileWriter.validateRelativePath(task.projectPath)

        if let recurrence = task.meta.recurrence, !recurrence.isEmpty {
            let fileURL = session.repoRootURL.appendingPathComponent(safeRel)
            let codec = session.codec
            let outcome = try await Task.detached(priority: .userInitiated) { () -> (Data, AnchorID) in
                let rawData = try Data(contentsOf: fileURL)
                let cloned = try RecurrenceCloner.cloneOnComplete(
                    anchorID: anchorID,
                    completionDate: completionDate,
                    in: rawData
                )
                let withActual = try codec.applyPatches(
                    [TaskLinePatch(anchorID: anchorID, newActualMinutes: actualMinutes)],
                    to: cloned.patchedData
                )
                try AtomicFileWriter.write(withActual, to: fileURL)
                return (withActual, cloned.clonedAnchorID)
            }.value
            _ = try await session.reindexFile(relativePath: safeRel, content: outcome.0)
            return "已完成周期任务（act:\(actualMinutes)m），新锚点 ^\(outcome.1.rawValue)"
        }

        let patch = TaskLinePatch(
            anchorID: anchorID,
            newStatus: .done,
            newActualMinutes: actualMinutes
        )
        await session.undoController.setReindexHandler { [weak session] _, relativePath, data in
            guard let session else { return }
            _ = try await session.reindexFile(relativePath: relativePath, content: data)
        }
        _ = try await session.undoController.applyAndRecord(
            patches: [patch],
            relativeFilePath: safeRel,
            scope: "timer",
            label: "计时完成 +\(actualMinutes)m"
        )
        return "已完成 ^\(anchorID.rawValue)（act:\(actualMinutes)m）"
    }

    private func dispatchCompletionNotification(
        coordinator: AppCoordinator,
        anchorID: AnchorID,
        title: String,
        actualMinutes: Int
    ) async {
        let payload = FocalNotificationPayload(
            id: "focal.timer.done.\(anchorID.rawValue)",
            category: .focusTimer,
            title: "专注完成：\(title)",
            body: "已记录 act:\(actualMinutes)m 并更新任务 ^\(anchorID.rawValue)",
            anchorID: anchorID,
            spaceID: coordinator.activeSpace?.id,
            fireDate: nil
        )
        let scheduler = coordinator.notificationScheduler ?? NoOpNotificationScheduler()
        try? await scheduler.schedule(payload)
    }

    private func restartTickLoop() {
        tickTask?.cancel()
        tickTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { break }
                await MainActor.run {
                    guard let self, self.isRunning else { return }
                    self.elapsedSeconds += 1
                }
            }
        }
    }

    private static func todayISOString() -> String {
        let comps = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        let year = comps.year ?? 2026
        let month = comps.month ?? 1
        let day = comps.day ?? 1
        if let date = FocalCalendarDate(year: year, month: month, day: day) {
            return date.isoString
        }
        return String(format: "%04d-%02d-%02d", year, month, day)
    }
}
#endif
