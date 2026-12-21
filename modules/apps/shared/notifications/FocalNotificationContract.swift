import Foundation
import FocalCore

/// Cross-platform notification category identifiers decoupled from `UserNotifications`.
public enum FocalNotificationCategory: String, Sendable, Equatable, Hashable, Codable, CaseIterable {
    case taskReminder = "focal.category.task_reminder"
    case focusTimer = "focal.category.focus_timer"
    case syncAlert = "focal.category.sync_alert"
}

/// Interactive action identifiers supported by Focal notifications across macOS and iOS.
public enum FocalNotificationActionID: String, Sendable, Equatable, Hashable, Codable, CaseIterable {
    case markDone = "focal.action.mark_done"
    case snooze15m = "focal.action.snooze_15m"
    case openTask = "focal.action.open_task"
}

/// Platform-neutral local notification payload scheduled for reminders, focus timers, or sync alerts.
public struct FocalNotificationPayload: Sendable, Equatable, Hashable, Codable, Identifiable {
    public let id: String
    public let category: FocalNotificationCategory
    public let title: String
    public let body: String
    public let anchorID: AnchorID?
    public let spaceID: String?
    public let fireDate: Date?
    public let userInfo: [String: String]

    public init(
        id: String = UUID().uuidString.lowercased(),
        category: FocalNotificationCategory,
        title: String,
        body: String,
        anchorID: AnchorID? = nil,
        spaceID: String? = nil,
        fireDate: Date? = nil,
        userInfo: [String: String] = [:]
    ) {
        self.id = id
        self.category = category
        self.title = title
        self.body = body
        self.anchorID = anchorID
        self.spaceID = spaceID
        self.fireDate = fireDate
        self.userInfo = userInfo
    }

    /// Deep link targeting the referenced task anchor when present.
    public var deepLinkURL: URL? {
        guard let anchorID else { return nil }
        return FocalIntentRoutes.url(for: .task(anchorID: anchorID, action: .open))
    }
}

/// Normalized response dispatched when a user taps a notification or its action button.
public struct FocalNotificationResponse: Sendable, Equatable, Hashable, Codable {
    public let payloadID: String
    public let actionID: FocalNotificationActionID
    public let anchorID: AnchorID?
    public let spaceID: String?

    public init(
        payloadID: String,
        actionID: FocalNotificationActionID,
        anchorID: AnchorID? = nil,
        spaceID: String? = nil
    ) {
        self.payloadID = payloadID
        self.actionID = actionID
        self.anchorID = anchorID
        self.spaceID = spaceID
    }
}

/// Platform adapter contract for scheduling local notifications (wired in Batch 4).
public protocol FocalNotificationSchedulerPort: Sendable {
    func requestAuthorization() async -> Bool
    func schedule(_ payload: FocalNotificationPayload) async throws
    func cancel(ids: [String]) async
    func cancelAll() async
}

/// Handler contract receiving normalized notification action callbacks.
public protocol FocalNotificationActionHandling: Sendable {
    func handle(_ response: FocalNotificationResponse) async
}

/// Safe no-op scheduler placeholder used before platform notification adapters are wired.
public actor NoOpNotificationScheduler: FocalNotificationSchedulerPort {
    public private(set) var scheduledPayloads: [FocalNotificationPayload] = []

    public init() {}

    public func requestAuthorization() async -> Bool { false }

    public func schedule(_ payload: FocalNotificationPayload) async throws {
        scheduledPayloads.removeAll { $0.id == payload.id }
        scheduledPayloads.append(payload)
    }

    public func cancel(ids: [String]) async {
        let drop = Set(ids)
        scheduledPayloads.removeAll { drop.contains($0.id) }
    }

    public func cancelAll() async {
        scheduledPayloads.removeAll()
    }
}
