import FocalCore
import Foundation

/// Deep-link routing (`focal://clip`, `focal://capture`, `focal://view`, `focal://task`, `focal://undo`)
/// and dual-track Path C Inbox linkage for clipped Markdown excerpts.
public extension AppCoordinator {
    /// Consumes and clears any pending `focal://clip` route request.
    func consumePendingClipRoute() -> FocalClipRouteRequest? {
        defer { pendingClipRoute = nil }
        return pendingClipRoute
    }

    /// Parses and dispatches a `focal://` deep link via `FocalIntentRoutes`.
    @discardableResult
    func handleDeepLink(_ url: URL) async -> Bool {
        guard let route = FocalIntentRoutes.parse(url) else { return false }
        switch route {
        case let .capture(text, _):
            pendingCaptureDraft = text ?? ""
            return true

        case let .clip(request):
            pendingClipRoute = request
            return true

        case let .view(id):
            await selectView(id: id)
            return true

        case let .task(anchorID, action):
            highlightedTaskAnchor = anchorID
            if let mapped = Self.status(for: action) {
                await toggleTaskStatus(anchorID: anchorID, to: mapped)
            } else if action == .toggleDone {
                await toggleTaskStatus(anchorID: anchorID, to: nil)
            }
            return true

        case let .undo(_, redo):
            if redo {
                await self.redo()
            } else {
                await self.undo()
            }
            return true
        }
    }

    /// Optionally mirrors a saved iCloud clip as a Focal Path C Inbox task (`inbox/<slug>--<id>.md`).
    @discardableResult
    func createInboxTaskFromClip(
        outcome: ClipSaveOutcome,
        excerpt: String,
        thought: String,
        tagsRaw: String,
        sourceURL: String
    ) async -> AnchorID? {
        guard activeSession != nil else { return nil }
        let parsedTags = ClipMarkdownBuilder.parseTags(tagsRaw).map { "#\($0)" }
        let mergedTags = parsedTags.contains("#clip") ? parsedTags : (["#clip"] + parsedTags)
        var bodyParts: [String] = [
            "> iCloud 摘录文件：`\(outcome.relativePath)`",
        ]
        let cleanURL = sourceURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanURL.isEmpty {
            bodyParts.append("> 来源链接：\(cleanURL)")
        }
        let cleanThought = thought.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanThought.isEmpty {
            bodyParts.append("## 感想\n\n\(cleanThought)")
        }
        let cleanExcerpt = excerpt.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanExcerpt.isEmpty {
            bodyParts.append("## 摘录原文\n\n\(cleanExcerpt)")
        }
        let draft = TaskCreateDraft(
            title: outcome.title,
            status: .todo,
            tags: mergedTags,
            projectPath: "inbox",
            bodyMarkdown: bodyParts.joined(separator: "\n\n")
        )
        return await createTask(draft)
    }

    private static func status(for action: FocalIntentRoute.TaskAction?) -> TaskStatus? {
        switch action {
        case .startDoing: return .doing
        case .block: return .blocked
        case .open, .toggleDone, .none: return nil
        }
    }
}
