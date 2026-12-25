#if os(iOS)
import FocalCore
import Foundation

/// Dispatches finalized iOS hybrid voice capture transcripts into Path C `inbox/` when a space is open.
@MainActor
enum iOSVoiceInboxDispatcher {
    static func dispatch(
        result: VoiceCaptureResult,
        fallbackTranscript: String,
        privacyMarkers: [String],
        coordinator: AppCoordinator
    ) async -> String {
        guard coordinator.activeSpace != nil else {
            if let url = FocalIntentRoutes.url(for: .capture(text: result.mergedTranscript, source: "ios-voice")) {
                _ = await coordinator.handleDeepLink(url)
            }
            return "当前未打开仓库，草稿已暂存；选择仓库后可新建入箱"
        }

        let lines = result.mergedTranscript
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let taskTitle = lines.first ?? fallbackTranscript
        var bodyParts: [String] = []
        if lines.count > 1 {
            bodyParts.append(lines.dropFirst().joined(separator: "\n"))
        }
        if !result.rawTranscript.isEmpty && result.rawTranscript != result.mergedTranscript {
            bodyParts.append("## 语音本地原文\n\n\(result.rawTranscript)")
        }
        let draft = TaskCreateDraft(
            title: taskTitle,
            status: .todo,
            tags: privacyMarkers,
            projectPath: "inbox",
            bodyMarkdown: bodyParts.joined(separator: "\n\n")
        )
        if await coordinator.createTask(draft) != nil {
            return "已写入仓库 inbox/ 并同步刷新列表"
        }
        return "写入仓库失败，请检查仓库权限或错误信息"
    }
}
#endif
