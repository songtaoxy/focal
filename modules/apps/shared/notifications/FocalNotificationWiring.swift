import Foundation
import FocalCore

#if canImport(UserNotifications)
import UserNotifications

/// `UserNotifications` scheduler adapter that degrades safely to `NoOpNotificationScheduler`
/// in CLI, test, unsigned, or unauthorized environments without ever crashing.
public actor UNUserNotificationScheduler: FocalNotificationSchedulerPort {
    private let fallback = NoOpNotificationScheduler()
    private var lastAuthorized: Bool = false

    public init() {}

    /// Builds system notification categories mapping Focal reminder, timer, and sync actions.
    public static func buildCategories() -> Set<UNNotificationCategory> {
        let markDone = UNNotificationAction(
            identifier: FocalNotificationActionID.markDone.rawValue,
            title: "完成",
            options: []
        )
        let snooze = UNNotificationAction(
            identifier: FocalNotificationActionID.snooze15m.rawValue,
            title: "稍后 15 分钟",
            options: []
        )
        let openTask = UNNotificationAction(
            identifier: FocalNotificationActionID.openTask.rawValue,
            title: "打开任务",
            options: [.foreground]
        )
        let taskActions = [markDone, snooze, openTask]
        return [
            UNNotificationCategory(
                identifier: FocalNotificationCategory.taskReminder.rawValue,
                actions: taskActions,
                intentIdentifiers: [],
                options: []
            ),
            UNNotificationCategory(
                identifier: FocalNotificationCategory.focusTimer.rawValue,
                actions: taskActions,
                intentIdentifiers: [],
                options: []
            ),
            UNNotificationCategory(
                identifier: FocalNotificationCategory.syncAlert.rawValue,
                actions: [openTask],
                intentIdentifiers: [],
                options: []
            ),
        ]
    }

    /// Registers Focal notification categories when running inside a valid `.app` bundle.
    public func registerCategories() {
        guard Self.hasValidAppBundle() else { return }
        UNUserNotificationCenter.current().setNotificationCategories(Self.buildCategories())
    }

    /// Converts a `UserNotifications` callback payload into a normalized `FocalNotificationResponse`.
    public static func parseResponse(
        identifier: String,
        actionIdentifier: String,
        userInfo: [AnyHashable: Any]
    ) -> FocalNotificationResponse? {
        let mappedAction: FocalNotificationActionID
        if actionIdentifier == UNNotificationDefaultActionIdentifier {
            mappedAction = .openTask
        } else if let known = FocalNotificationActionID(rawValue: actionIdentifier) {
            mappedAction = known
        } else {
            return nil
        }
        let anchorID = (userInfo["anchorID"] as? String).flatMap { AnchorID(rawValue: $0) }
        let spaceID = userInfo["spaceID"] as? String
        return FocalNotificationResponse(
            payloadID: identifier,
            actionID: mappedAction,
            anchorID: anchorID,
            spaceID: spaceID
        )
    }

    public func requestAuthorization() async -> Bool {
        guard Self.hasValidAppBundle() else {
            lastAuthorized = false
            return false
        }
        let center = UNUserNotificationCenter.current()
        do {
            let granted = try await center.requestAuthorization(options: [.alert, .sound, .badge])
            lastAuthorized = granted
            if granted {
                center.setNotificationCategories(Self.buildCategories())
            }
            return granted
        } catch {
            lastAuthorized = false
            return false
        }
    }

    public func schedule(_ payload: FocalNotificationPayload) async throws {
        guard Self.hasValidAppBundle(), await isEffectivelyAuthorized() else {
            try await fallback.schedule(payload)
            return
        }
        let content = UNMutableNotificationContent()
        content.title = payload.title
        content.body = payload.body
        content.categoryIdentifier = payload.category.rawValue
        content.sound = .default

        var info: [String: String] = payload.userInfo
        if let anchorID = payload.anchorID {
            info["anchorID"] = anchorID.rawValue
        }
        if let spaceID = payload.spaceID {
            info["spaceID"] = spaceID
        }
        if let deepLink = payload.deepLinkURL {
            info["deepLink"] = deepLink.absoluteString
        }
        content.userInfo = info

        let trigger: UNNotificationTrigger?
        if let fireDate = payload.fireDate {
            let interval = fireDate.timeIntervalSinceNow
            trigger = interval > 0
                ? UNTimeIntervalNotificationTrigger(timeInterval: max(1, interval), repeats: false)
                : nil
        } else {
            trigger = nil
        }

        let request = UNNotificationRequest(identifier: payload.id, content: content, trigger: trigger)
        do {
            try await UNUserNotificationCenter.current().add(request)
        } catch {
            try await fallback.schedule(payload)
        }
    }

    public func cancel(ids: [String]) async {
        await fallback.cancel(ids: ids)
        guard Self.hasValidAppBundle() else { return }
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ids)
    }

    public func cancelAll() async {
        await fallback.cancelAll()
        guard Self.hasValidAppBundle() else { return }
        UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
    }

    public func fallbackScheduledPayloads() async -> [FocalNotificationPayload] {
        await fallback.scheduledPayloads
    }

    private func isEffectivelyAuthorized() async -> Bool {
        if lastAuthorized { return true }
        let allowed = await Self.fetchAuthorizationAllowed()
        lastAuthorized = allowed
        return allowed
    }

    private nonisolated static func fetchAuthorizationAllowed() async -> Bool {
        await withCheckedContinuation { continuation in
            UNUserNotificationCenter.current().getNotificationSettings { settings in
                let allowed = settings.authorizationStatus == .authorized
                    || settings.authorizationStatus == .provisional
                continuation.resume(returning: allowed)
            }
        }
    }

    /// Prevents ObjC `NSInternalInconsistencyException` when invoked from unsigned CLI binaries.
    private static func hasValidAppBundle() -> Bool {
        guard let bundleID = Bundle.main.bundleIdentifier, !bundleID.isEmpty else {
            return false
        }
        return Bundle.main.bundleURL.pathExtension.lowercased() == "app"
    }
}
#endif

/// Concrete `FocalNotificationActionHandling` wiring interactive notification responses
/// (`markDone`, `snooze15m`, `openTask`) to `AppCoordinator`, `SpaceRegistry`, and `focal://` routes.
public final class FocalNotificationActionHandler: FocalNotificationActionHandling, @unchecked Sendable {
    private weak var coordinator: AppCoordinator?
    private let spaceRegistry: SpaceRegistry?
    private let scheduler: any FocalNotificationSchedulerPort
    private let snoozeDuration: TimeInterval

    public init(
        coordinator: AppCoordinator,
        spaceRegistry: SpaceRegistry? = nil,
        scheduler: any FocalNotificationSchedulerPort = NoOpNotificationScheduler(),
        snoozeDuration: TimeInterval = 15 * 60
    ) {
        self.coordinator = coordinator
        self.spaceRegistry = spaceRegistry
        self.scheduler = scheduler
        self.snoozeDuration = snoozeDuration
    }

    public func handle(_ response: FocalNotificationResponse) async {
        if let spaceID = response.spaceID {
            await ensureSpaceActive(spaceID)
        }
        switch response.actionID {
        case .markDone:
            guard let anchorID = response.anchorID else { return }
            await MainActor.run { [weak coordinator] in
                guard let coordinator else { return }
                Task { @MainActor in
                    await coordinator.toggleTaskStatus(anchorID: anchorID, to: .done)
                }
            }

        case .snooze15m:
            await scheduler.cancel(ids: [response.payloadID])
            let snoozed = FocalNotificationPayload(
                id: "\(response.payloadID).snooze",
                category: .taskReminder,
                title: "任务提醒（已延后 15 分钟）",
                body: response.anchorID.map { "锚点 \($0.rawValue) 待处理" } ?? "请回到 Focal 继续处理",
                anchorID: response.anchorID,
                spaceID: response.spaceID,
                fireDate: Date().addingTimeInterval(snoozeDuration)
            )
            try? await scheduler.schedule(snoozed)

        case .openTask:
            guard let anchorID = response.anchorID,
                  let deepLink = FocalIntentRoutes.url(for: .task(anchorID: anchorID, action: .open)) else {
                return
            }
            _ = await handleDeepLink(deepLink)
        }
    }

    /// Dispatches a `focal://` URL directly through the bound `AppCoordinator`.
    @discardableResult
    public func handleDeepLink(_ url: URL) async -> Bool {
        guard let coordinator else { return false }
        return await coordinator.handleDeepLink(url)
    }

    private func ensureSpaceActive(_ spaceID: String) async {
        if let coordinator {
            let currentID = await MainActor.run { coordinator.activeSpace?.id }
            if currentID == spaceID { return }
            await coordinator.switchToSpace(id: spaceID)
            return
        }
        _ = try? await spaceRegistry?.switchTo(spaceID: spaceID)
    }
}
