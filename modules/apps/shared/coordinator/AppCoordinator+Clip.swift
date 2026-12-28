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
            if id.lowercased() == "clips" {
                await selectClipVault()
            } else {
                await selectView(id: id)
            }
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

    /// Switches the main detail pane to the shared iCloud Clip Vault browser and refreshes items.
    func selectClipVault() async {
        isAnalyticsSelected = false
        isClipVaultSelected = true
        selectedProjectPath = nil
        selectedViewSpec = nil
        clearSearch()
        await refreshClipVault()
    }

    /// Scans the active Clip Vault folder off the main thread and updates badge counts.
    func refreshClipVault() async {
        clipVaultLoading = true
        let location = await ClipVaultService.shared.currentLocation()
        let snapshot = await ClipVaultService.shared.listClips()
        clipVaultLocation = location
        clipVaultItems = snapshot.items
        clipVaultPendingCount = snapshot.pendingCount
        clipVaultLoading = false
    }

    /// Binds a user-selected iCloud or local folder via Security-Scoped Bookmark and refreshes clips.
    @discardableResult
    func bindClipVaultFolder(_ url: URL) async -> Bool {
        do {
            _ = try await ClipVaultService.shared.bindCustomICloudFolder(url)
            await refreshClipVault()
            return true
        } catch {
            presentError(error)
            return false
        }
    }

    /// Clears any custom bookmark binding and reverts to the default iCloud Drive container.
    func resetClipVaultFolder() async {
        _ = await ClipVaultService.shared.resetToDefaultICloudFolder()
        await refreshClipVault()
    }

    /// Moves a clip into `archive/YYYY-MM/` and refreshes the vault list.
    @discardableResult
    func archiveClip(relativePath: String) async -> Bool {
        do {
            _ = try await ClipVaultService.shared.archiveClip(relativePath: relativePath)
            await refreshClipVault()
            return true
        } catch {
            presentError(error)
            return false
        }
    }

    /// Restores an archived clip back to the vault root and refreshes the vault list.
    @discardableResult
    func restoreClip(relativePath: String) async -> Bool {
        do {
            _ = try await ClipVaultService.shared.restoreClip(relativePath: relativePath)
            await refreshClipVault()
            return true
        } catch {
            presentError(error)
            return false
        }
    }

    /// Moves a clip to the system Trash and refreshes the vault list.
    @discardableResult
    func trashClip(relativePath: String) async -> Bool {
        do {
            try await ClipVaultService.shared.trashClip(relativePath: relativePath)
            await refreshClipVault()
            return true
        } catch {
            presentError(error)
            return false
        }
    }

    /// Converts an existing iCloud clip into a Path C task (undo-safe) and optionally archives the clip.
    @discardableResult
    func convertClipToTask(
        _ item: ClipVaultItem,
        projectPath: String = "inbox",
        priority: Priority? = nil,
        archiveAfter: Bool = true
    ) async -> AnchorID? {
        guard activeSession != nil else { return nil }
        let normalizedTags = item.tags.map { tag in tag.hasPrefix("#") ? tag : "#\(tag)" }
        let mergedTags = normalizedTags.contains("#clip") ? normalizedTags : (["#clip"] + normalizedTags)
        let targetProject = ProjectNode.normalizePath(projectPath).isEmpty ? "inbox" : ProjectNode.normalizePath(projectPath)
        var bodyParts: [String] = ["> iCloud 摘录文件：`\(item.relativePath)`"]
        let cleanURL = item.sourceUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanURL.isEmpty { bodyParts.append("> 来源链接：\(cleanURL)") }
        if !item.thoughtMarkdown.isEmpty { bodyParts.append("## 感想\n\n\(item.thoughtMarkdown)") }
        if !item.contextMarkdown.isEmpty { bodyParts.append("## 上下文\n\n\(item.contextMarkdown)") }
        let excerpt = item.excerptMarkdown.isEmpty ? item.rawBodyMarkdown : item.excerptMarkdown
        if !excerpt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            bodyParts.append("## 摘录原文\n\n\(excerpt)")
        }
        let draft = TaskCreateDraft(
            title: item.title,
            status: .todo,
            priority: priority,
            tags: mergedTags,
            projectPath: targetProject,
            bodyMarkdown: bodyParts.joined(separator: "\n\n")
        )
        guard let anchorID = await createTask(draft) else { return nil }
        clipVaultLastConvertedAnchor = anchorID
        clipVaultLastConvertedTitle = item.title
        if archiveAfter && !item.isArchived {
            _ = await archiveClip(relativePath: item.relativePath)
        }
        return anchorID
    }

    /// Leaves Clip Vault / Analytics and opens the specified task inside the task inspector.
    func jumpToTask(anchorID: AnchorID) async {
        isClipVaultSelected = false
        isAnalyticsSelected = false
        highlightedTaskAnchor = anchorID
        editingTaskAnchor = anchorID
        await refreshActiveView()
    }

    func dismissClipVaultConvertedBanner() {
        clipVaultLastConvertedAnchor = nil
        clipVaultLastConvertedTitle = nil
    }

    private static func status(for action: FocalIntentRoute.TaskAction?) -> TaskStatus? {
        switch action {
        case .startDoing: return .doing
        case .block: return .blocked
        case .open, .toggleDone, .none: return nil
        }
    }
}
