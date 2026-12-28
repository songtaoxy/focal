import Foundation
import FocalCore

/// Wave 4 Multi-Space, interactive notification, and focus-timer helpers for `AppCoordinator`.
extension AppCoordinator {
    /// Attaches a `SpaceRegistry` and begins forwarding aggregated change events to `@MainActor`.
    public func bindSpaceRegistry(_ registry: SpaceRegistry) async {
        self.spaceRegistry = registry
        await registry.setChangeListener { [weak self] event in
            Task { @MainActor [weak self] in
                await self?.handleRegistryChange(event)
            }
        }
        registeredSpaces = await registry.allSpaces()
    }

    /// Registers a workspace descriptor in the bound registry and refreshes the space list.
    public func registerSpace(_ space: SpaceDescriptor) async {
        guard let registry = spaceRegistry else {
            if !registeredSpaces.contains(where: { $0.id == space.id }) {
                registeredSpaces.append(space)
            }
            return
        }
        await registry.register(space)
        registeredSpaces = await registry.allSpaces()
    }

    /// Switches to an isolated workspace managed by `SpaceRegistry` off `@MainActor`.
    public func switchToSpace(
        id spaceID: String,
        databaseURL: URL? = nil,
        keepPreviousSessionOpen: Bool = true
    ) async {
        guard let registry = spaceRegistry else {
            errorBannerMessage = "SpaceRegistry is not configured"
            return
        }
        isLoading = true
        errorBannerMessage = nil
        do {
            let switched = try await registry.switchTo(
                spaceID: spaceID,
                databaseURL: databaseURL,
                keepPreviousSessionOpen: keepPreviousSessionOpen
            )
            activeSpace = switched.space
            activeSession = switched.session
            let specs = ensureAllTasksPreset(in: await switched.session.currentViewSpecs())
            let issues = await switched.session.currentViewIssues()
            viewPresets = specs
            viewLoadIssues = issues
            selectedViewSpec = resolvePreferredView(from: specs)
            await refreshActiveView()
            await refreshUndoState()
        } catch {
            presentError(error)
        }
        isLoading = false
    }

    public func reloadRegisteredSpaces() async {
        guard let registry = spaceRegistry else { return }
        registeredSpaces = await registry.allSpaces()
    }

    public func clearBackgroundSpaceChanges(spaceID: String? = nil) {
        if let spaceID {
            backgroundSpaceChanges.removeAll { $0.spaceID == spaceID }
        } else {
            backgroundSpaceChanges.removeAll()
        }
    }

    /// Configures the local notification scheduler used for task reminders and focus timers.
    public func bindNotificationScheduler(_ scheduler: any FocalNotificationSchedulerPort) {
        self.notificationScheduler = scheduler
    }

    /// Builds a `FocalNotificationActionHandler` bound to this coordinator and current registry/scheduler.
    public func makeNotificationActionHandler(
        snoozeDuration: TimeInterval = 15 * 60
    ) -> FocalNotificationActionHandler {
        FocalNotificationActionHandler(
            coordinator: self,
            spaceRegistry: spaceRegistry,
            scheduler: notificationScheduler ?? NoOpNotificationScheduler(),
            snoozeDuration: snoozeDuration
        )
    }

    /// Handles a normalized interactive notification response directly on `@MainActor`.
    public func handleNotificationResponse(_ response: FocalNotificationResponse) async {
        let handler = makeNotificationActionHandler()
        await handler.handle(response)
    }

    /// Schedules a task reminder notification using the configured scheduler (NoOp fallback if unset).
    public func scheduleTaskReminder(
        anchorID: AnchorID,
        title: String,
        body: String,
        fireDate: Date? = nil
    ) async {
        let payload = FocalNotificationPayload(
            id: "focal.reminder.\(anchorID.rawValue)",
            category: .taskReminder,
            title: title,
            body: body,
            anchorID: anchorID,
            spaceID: activeSpace?.id,
            fireDate: fireDate
        )
        let scheduler = notificationScheduler ?? NoOpNotificationScheduler()
        do {
            try await scheduler.schedule(payload)
        } catch {
            presentError(error)
        }
    }

    /// Starts a focus countdown linked to a task anchor and schedules its completion alert.
    public func startFocusTimer(
        anchorID: AnchorID,
        durationSeconds: TimeInterval,
        title: String = "专注计时结束"
    ) async {
        let safeDuration = max(1, durationSeconds)
        let endsAt = Date().addingTimeInterval(safeDuration)
        activeTimerAnchor = anchorID
        activeTimerEndsAt = endsAt
        let payload = FocalNotificationPayload(
            id: "focal.timer.\(anchorID.rawValue)",
            category: .focusTimer,
            title: title,
            body: "任务 \(anchorID.rawValue) 专注时段已完成",
            anchorID: anchorID,
            spaceID: activeSpace?.id,
            fireDate: endsAt
        )
        let scheduler = notificationScheduler ?? NoOpNotificationScheduler()
        do {
            try await scheduler.schedule(payload)
        } catch {
            presentError(error)
        }
    }

    /// Cancels the active focus timer and removes its pending notification.
    public func cancelFocusTimer() async {
        if let anchorID = activeTimerAnchor {
            let scheduler = notificationScheduler ?? NoOpNotificationScheduler()
            await scheduler.cancel(ids: ["focal.timer.\(anchorID.rawValue)"])
        }
        activeTimerAnchor = nil
        activeTimerEndsAt = nil
    }

    private func handleRegistryChange(_ event: SpaceRegistryChangeEvent) async {
        if event.isActiveSpace, let sessionEvent = event.sessionEvent {
            await handleSessionChange(sessionEvent)
        } else {
            backgroundSpaceChanges.append(event)
            if backgroundSpaceChanges.count > 100 {
                backgroundSpaceChanges.removeFirst(backgroundSpaceChanges.count - 100)
            }
        }
    }
}
