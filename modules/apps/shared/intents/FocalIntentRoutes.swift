import Foundation
import FocalCore

/// Payload carried by `focal://clip` deep links from Dynamic Island, Shortcuts, Back Tap, or Share Extension.
public struct FocalClipRouteRequest: Sendable, Equatable, Hashable {
    public let text: String?
    public let sourceURL: String?
    public let title: String?
    public let sourceApp: String?
    public let quickSave: Bool

    public init(
        text: String? = nil,
        sourceURL: String? = nil,
        title: String? = nil,
        sourceApp: String? = nil,
        quickSave: Bool = false
    ) {
        self.text = text
        self.sourceURL = sourceURL
        self.title = title
        self.sourceApp = sourceApp
        self.quickSave = quickSave
    }
}

/// Pure value routes decoded from `focal://` deep links across macOS, iOS, shortcuts, and widgets.
public enum FocalIntentRoute: Sendable, Equatable, Hashable {
    public enum TaskAction: String, Sendable, Equatable, Hashable {
        case open
        case toggleDone = "toggle_done"
        case startDoing = "start_doing"
        case block
    }

    case capture(text: String?, source: String?)
    case clip(FocalClipRouteRequest)
    case view(id: String)
    case task(anchorID: AnchorID, action: TaskAction?)
    case undo(scope: String?, redo: Bool)
}

/// Stateless parser and builder for `focal://` URLs (`capture`, `clip`, `view`, `task`, `undo`).
public enum FocalIntentRoutes: Sendable {
    public static let scheme = "focal"

    public static func parse(_ urlString: String) -> FocalIntentRoute? {
        guard let url = URL(string: urlString) else { return nil }
        return parse(url)
    }

    public static func parse(_ url: URL) -> FocalIntentRoute? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme?.lowercased() == scheme else {
            return nil
        }

        let host = (components.host ?? "").lowercased()
        let pathSegments = components.path
            .split(separator: "/", omittingEmptySubsequences: true)
            .map(String.init)
        let queryMap = Dictionary(
            (components.queryItems ?? []).map { ($0.name.lowercased(), $0.value ?? "") },
            uniquingKeysWith: { _, latest in latest }
        )

        switch host {
        case "capture":
            return .capture(text: nonEmpty(queryMap["text"]), source: nonEmpty(queryMap["source"]))

        case "clip":
            let quickRaw = queryMap["quick"]?.lowercased()
            let quick = (quickRaw == "1" || quickRaw == "true" || quickRaw == "yes")
            return .clip(
                FocalClipRouteRequest(
                    text: nonEmpty(queryMap["text"]),
                    sourceURL: nonEmpty(queryMap["url"]),
                    title: nonEmpty(queryMap["title"]),
                    sourceApp: nonEmpty(queryMap["app"]),
                    quickSave: quick
                )
            )

        case "view":
            guard let viewID = nonEmpty(pathSegments.first) ?? nonEmpty(queryMap["id"]) else { return nil }
            return .view(id: viewID)

        case "task":
            let rawAnchor = nonEmpty(pathSegments.first) ?? nonEmpty(queryMap["anchor"])
            guard let rawAnchor, let anchorID = AnchorID(rawValue: rawAnchor.lowercased()) else {
                return nil
            }
            let action = queryMap["action"].flatMap { FocalIntentRoute.TaskAction(rawValue: $0.lowercased()) }
            return .task(anchorID: anchorID, action: action)

        case "undo":
            let scope = nonEmpty(queryMap["scope"])
            let redoFlag = queryMap["redo"]?.lowercased()
            let isRedo = (redoFlag == "true" || redoFlag == "1" || redoFlag == "yes")
            return .undo(scope: scope, redo: isRedo)

        default:
            return nil
        }
    }

    /// Builds a canonical `focal://` deep-link URL for the given route.
    public static func url(for route: FocalIntentRoute) -> URL? {
        var components = URLComponents()
        components.scheme = scheme
        var queryItems: [URLQueryItem] = []

        switch route {
        case let .capture(text, source):
            components.host = "capture"
            if let text, !text.isEmpty { queryItems.append(URLQueryItem(name: "text", value: text)) }
            if let source, !source.isEmpty { queryItems.append(URLQueryItem(name: "source", value: source)) }

        case let .clip(req):
            components.host = "clip"
            if let text = req.text, !text.isEmpty { queryItems.append(URLQueryItem(name: "text", value: text)) }
            if let url = req.sourceURL, !url.isEmpty { queryItems.append(URLQueryItem(name: "url", value: url)) }
            if let title = req.title, !title.isEmpty { queryItems.append(URLQueryItem(name: "title", value: title)) }
            if let app = req.sourceApp, !app.isEmpty { queryItems.append(URLQueryItem(name: "app", value: app)) }
            if req.quickSave { queryItems.append(URLQueryItem(name: "quick", value: "1")) }

        case let .view(id):
            guard !id.isEmpty else { return nil }
            components.host = "view"
            components.path = "/\(id)"

        case let .task(anchorID, action):
            components.host = "task"
            components.path = "/\(anchorID.rawValue)"
            if let action { queryItems.append(URLQueryItem(name: "action", value: action.rawValue)) }

        case let .undo(scope, redo):
            components.host = "undo"
            if let scope, !scope.isEmpty { queryItems.append(URLQueryItem(name: "scope", value: scope)) }
            if redo { queryItems.append(URLQueryItem(name: "redo", value: "true")) }
        }

        if !queryItems.isEmpty { components.queryItems = queryItems }
        return components.url
    }

    private static func nonEmpty(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }
}
