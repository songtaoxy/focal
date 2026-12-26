#if os(iOS)
import FocalCore
import Foundation

/// Dispatches finalized iOS hybrid voice capture transcripts directly into `focal.mtable` (zero empty `.md`
/// for pure short todos) or into Path C `inbox/` with incremental `MDToMTableIngestor` absorption.
@MainActor
enum iOSVoiceInboxDispatcher {
    static func dispatch(
        result: VoiceCaptureResult,
        fallbackTranscript: String,
        privacyMarkers: [String],
        coordinator: AppCoordinator,
        mtableSession: iOSFocalMTableSession? = nil
    ) async -> String {
        let lines = result.mergedTranscript
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let taskTitle = lines.first ?? fallbackTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        var bodyParts: [String] = []
        if lines.count > 1 {
            bodyParts.append(lines.dropFirst().joined(separator: "\n"))
        }
        if !result.rawTranscript.isEmpty && result.rawTranscript != result.mergedTranscript {
            bodyParts.append("## 语音本地原文\n\n\(result.rawTranscript)")
        }

        let isPureShortTodo = bodyParts.isEmpty
            && privacyMarkers.isEmpty
            && !taskTitle.isEmpty
            && !taskTitle.contains(where: \.isNewline)
        if isPureShortTodo,
           let mtableSession,
           mtableSession.activeCoordinator != nil,
           await mtableSession.addLightweightTodo(title: taskTitle) != nil {
            return "已直接记入 focal.mtable 待办（零空 .md）"
        }

        guard coordinator.activeSpace != nil else {
            if let url = FocalIntentRoutes.url(for: .capture(text: result.mergedTranscript, source: "ios-voice")) {
                _ = await coordinator.handleDeepLink(url)
            }
            return "当前未打开仓库，草稿已暂存；选择仓库后可新建入箱"
        }

        let draft = TaskCreateDraft(
            title: taskTitle,
            status: .todo,
            tags: privacyMarkers,
            projectPath: "inbox",
            bodyMarkdown: bodyParts.joined(separator: "\n\n")
        )
        if await coordinator.createTask(draft) != nil {
            if let mtableSession, mtableSession.activeCoordinator != nil {
                await mtableSession.refreshOnForeground()
                return "已写入仓库 inbox/ 并同步纳管进 focal.mtable"
            }
            return "已写入仓库 inbox/ 并同步刷新列表"
        }
        return "写入仓库失败，请检查仓库权限或错误信息"
    }
}
#endif
