#if os(iOS)
import ActivityKit
import Foundation

/// ActivityKit attributes driving the persistent Dynamic Island / Lock Screen reading clip capsule.
public struct FocalClipActivityAttributes: ActivityAttributes, Sendable {
    public struct ContentState: Codable, Hashable, Sendable {
        public var clippedCount: Int
        public var lastFilename: String

        public init(clippedCount: Int = 0, lastFilename: String = "复制后点胶囊存为 MD") {
            self.clippedCount = clippedCount
            self.lastFilename = lastFilename
        }
    }

    public var sessionTitle: String

    public init(sessionTitle: String = "Focal 阅读摘录") {
        self.sessionTitle = sessionTitle
    }
}

/// Manages the optional Dynamic Island reading capsule session so users reading in third-party apps
/// can tap the Dynamic Island pill (`focal://clip?quick=1`) immediately after copying any excerpt.
@MainActor
enum FocalClipReadingSession {
    static var isActive: Bool {
        !Activity<FocalClipActivityAttributes>.activities.isEmpty
    }

    static func setEnabled(_ enabled: Bool) async {
        if enabled {
            await startIfNeeded()
        } else {
            await stopAll()
        }
    }

    static func startIfNeeded() async {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        guard Activity<FocalClipActivityAttributes>.activities.isEmpty else { return }
        let attrs = FocalClipActivityAttributes()
        let initialState = FocalClipActivityAttributes.ContentState()
        let content = ActivityContent(state: initialState, staleDate: nil)
        _ = try? Activity.request(attributes: attrs, content: content, pushType: nil)
    }

    static func recordSavedClip(filename: String) async {
        for activity in Activity<FocalClipActivityAttributes>.activities {
            var next = activity.content.state
            next.clippedCount += 1
            next.lastFilename = filename
            await activity.update(ActivityContent(state: next, staleDate: nil))
        }
    }

    static func stopAll() async {
        for activity in Activity<FocalClipActivityAttributes>.activities {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }
}
#endif
