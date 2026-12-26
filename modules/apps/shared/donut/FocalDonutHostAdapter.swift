import Foundation
import FocalCore
import DonutKit

/// Bridges `AppCoordinator` selection/tasks with `DonutHostAdapter` context capture and undoable write-backs.
@MainActor
public final class FocalDonutHostAdapter: DonutHostAdapter {
    public nonisolated let hostID: DonutHostID = .focal
    public nonisolated let capabilities: DonutHostCapabilities = [.createTasks, .insertContent, .replaceSelection]

    private weak var coordinator: AppCoordinator?

    public init(coordinator: AppCoordinator) {
        self.coordinator = coordinator
    }

    public func captureContext(for trigger: DonutTrigger) async throws -> DonutContextEnvelope {
        if coordinator?.isClipVaultSelected == true,
           let item = coordinator?.selectedClipVaultItem {
            let clipText = Self.formatClipContext(item)
            let isPrivate = Self.isPrivateClip(item, formattedContext: clipText)
            return DonutContextEnvelope(
                hostID: .focal,
                privacy: isPrivate ? .localOnly : .standard,
                preferredSlot: isPrivate ? .local : (trigger == .commandOrb ? .fast : .balanced),
                selectionText: clipText,
                metadata: [
                    "mode": "clip_analysis",
                    "contextTitle": "摘录：\(item.title)",
                    "relativePath": item.relativePath,
                    "trigger": trigger.rawValue,
                ]
            )
        }

        if let selectedAnchor = coordinator?.editingTaskAnchor ?? coordinator?.highlightedTaskAnchor,
           let task = coordinator?.taskNode(for: selectedAnchor) {
            let isPrivate = Self.isPrivateTask(task)
            let notesBlock = task.notes.isEmpty ? "" : "\n" + task.notes.joined(separator: "\n")
            let selection = "\(task.title)\(notesBlock)"
            return DonutContextEnvelope(
                hostID: .focal,
                privacy: isPrivate ? .localOnly : .standard,
                preferredSlot: isPrivate ? .local : .balanced,
                selectionText: selection,
                metadata: [
                    "anchorID": task.anchorID.rawValue,
                    "projectPath": task.projectPath,
                    "mode": "patch_task",
                    "contextTitle": "任务：\(task.title)",
                    "trigger": trigger.rawValue,
                ]
            )
        }

        let visibleTasks = (coordinator?.searchResults ?? coordinator?.snapshot?.tasks ?? [])
            .filter { !Self.isPrivateTask($0) }
            .prefix(10)
        let summary = visibleTasks.map { "- \($0.status.dslToken) \($0.title)" }.joined(separator: "\n")
        return DonutContextEnvelope(
            hostID: .focal,
            privacy: .standard,
            preferredSlot: trigger == .commandOrb ? .fast : .balanced,
            selectionText: summary.isEmpty ? nil : summary,
            metadata: ["mode": "create_tasks", "trigger": trigger.rawValue]
        )
    }

    public static func formatClipContext(_ item: ClipVaultItem) -> String {
        var sections: [String] = ["标题：\(item.title)"]
        let sourceParts = [
            item.sourceTitle.trimmingCharacters(in: .whitespacesAndNewlines),
            item.site.trimmingCharacters(in: .whitespacesAndNewlines),
            item.sourceApp.trimmingCharacters(in: .whitespacesAndNewlines),
            item.sourceUrl.trimmingCharacters(in: .whitespacesAndNewlines),
        ].filter { !$0.isEmpty }
        if !sourceParts.isEmpty {
            sections.append("来源：\(sourceParts.joined(separator: " | "))")
        }
        let cleanTags = item.tags
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if !cleanTags.isEmpty {
            sections.append("标签：\(cleanTags.joined(separator: ", "))")
        }
        let excerpt = item.excerptMarkdown.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawBody = item.rawBodyMarkdown.trimmingCharacters(in: .whitespacesAndNewlines)
        let bodyText = excerpt.isEmpty ? rawBody : excerpt
        if !bodyText.isEmpty {
            sections.append("原文：\n\(bodyText)")
        }
        let context = item.contextMarkdown.trimmingCharacters(in: .whitespacesAndNewlines)
        if !context.isEmpty {
            sections.append("背景：\n\(context)")
        }
        let thought = item.thoughtMarkdown.trimmingCharacters(in: .whitespacesAndNewlines)
        if !thought.isEmpty {
            sections.append("感想：\n\(thought)")
        }
        return sections.joined(separator: "\n\n")
    }

    public func applyProposal(_ proposal: DonutWriteProposal) async throws -> DonutApplyReceipt {
        guard let coordinator else {
            return DonutApplyReceipt(applied: false, undoDescription: "工作区未就绪")
        }

        if let targetID = proposal.targetID, targetID.hasPrefix("patch:") {
            let rawAnchor = String(targetID.dropFirst("patch:".count))
            guard let anchorID = AnchorID(rawValue: rawAnchor) else {
                return DonutApplyReceipt(applied: false, undoDescription: "无效的任务锚点标识")
            }
            let lines = Self.extractTaskLines(from: proposal.content)
            guard let updatedTitle = lines.first, !updatedTitle.isEmpty else {
                return DonutApplyReceipt(applied: false, undoDescription: "未解析到有效的任务标题")
            }
            let ok = await coordinator.patchTask(
                TaskLinePatch(anchorID: anchorID, newTitle: updatedTitle),
                label: proposal.summary
            )
            return DonutApplyReceipt(applied: ok, undoDescription: ok ? "已更新任务（支持 ⌘Z 撤销）" : "更新任务失败")
        }

        let lines = Self.extractTaskLines(from: proposal.content)
        var createdCount = 0
        for title in lines {
            if await coordinator.createTask(TaskCreateDraft(title: title, projectPath: coordinator.selectedProjectPath)) != nil {
                createdCount += 1
            }
        }
        return DonutApplyReceipt(
            applied: createdCount > 0,
            undoDescription: createdCount > 0 ? "已入箱 \(createdCount) 条任务（支持 ⌘Z 撤销）" : "未生成可入箱的任务"
        )
    }

    public static func containsPrivacyMarker(_ text: String) -> Bool {
        let lower = text.lowercased()
        return lower.contains("#private") || lower.contains("@local")
    }

    public static func isPrivateClip(_ item: ClipVaultItem, formattedContext: String? = nil) -> Bool {
        let privateTags: Set<String> = ["#private", "@local", "private", "local"]
        if item.tags.contains(where: { privateTags.contains($0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) }) {
            return true
        }
        return containsPrivacyMarker(formattedContext ?? formatClipContext(item))
    }

    public static func isPrivateTask(_ task: TaskNode) -> Bool {
        if task.meta.requiresPrivacyCircuitBreaker { return true }
        return containsPrivacyMarker(task.rawLine + " " + task.title)
    }

    public static func extractTaskLines(from raw: String) -> [String] {
        raw.components(separatedBy: .newlines).compactMap { line in
            var s = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !s.isEmpty else { return nil }
            for prefix in ["- [ ] ", "- [x] ", "- [X] ", "- [-] ", "- [>] ", "- ", "* "] {
                if s.hasPrefix(prefix) {
                    s = String(s.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
                    break
                }
            }
            if let range = s.range(of: #"^\d+[\.\)]\s+"#, options: .regularExpression) {
                s = String(s[range.upperBound...]).trimmingCharacters(in: .whitespaces)
            }
            return s.isEmpty ? nil : s
        }
    }
}
