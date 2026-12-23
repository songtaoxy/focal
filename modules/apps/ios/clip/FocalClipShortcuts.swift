#if os(iOS)
import AppIntents
import FocalCore
import FocalDesign
import SwiftUI

/// System-wide floating capsule intent (`openAppWhenRun = false`)!
/// Bind to iPhone **Back Tap (轻点背面)**, **Action Button (动作按钮)**, or **Control Center (控制中心)**:
/// Copy in ANY app -> trigger -> iOS displays an in-place top floating capsule snippet while saving `.md` to iCloud!
struct FocalQuickClipClipboardIntent: AppIntent {
    static let title: LocalizedStringResource = "摘录剪贴板为 Markdown"
    static let description = IntentDescription("无需切换应用，直接将当前剪贴板内容保存为 iCloud Markdown 文件并弹出系统胶囊确认。")
    static let openAppWhenRun: Bool = false

    @Parameter(title: "附加感想（可选）", default: "")
    var thought: String

    @Parameter(title: "标签（逗号分隔，可选）", default: "")
    var tags: String

    @Parameter(title: "遇到重复时强制另存", default: false)
    var allowDuplicate: Bool

    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetView {
        let snap = await iOSPasteboardExtractor.extractCurrent()
        guard !snap.isEmpty else {
            return .result(
                dialog: IntentDialog("剪贴板中没有可摘录的文本"),
                view: FocalClipSnippetCapsuleView(
                    statusIcon: "exclamationmark.circle.fill",
                    isSuccess: false,
                    headline: "剪贴板暂无文本",
                    subtitle: "请先在任意应用中复制重要内容后再触发摘录"
                )
            )
        }

        let settings = await ClipVaultService.shared.loadSettings()
        let mergedTags = tags.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? settings.defaultTags
            : tags
        let req = ClipDraftRequest(
            markdownExcerpt: snap.markdownExcerpt,
            plainTextExcerpt: snap.plainTextExcerpt,
            formatMode: settings.preferredFormat,
            thought: thought,
            tags: mergedTags,
            sourceUrl: snap.detectedURL,
            sourceApp: snap.detectedSite == "ios" ? "iPhone" : snap.detectedSite,
            site: snap.detectedSite,
            dirMode: settings.dirMode,
            quoteExcerpt: settings.quoteExcerpt,
            includeContext: settings.includeContext,
            createdAt: snap.capturedAt
        )

        do {
            let outcome = try await ClipVaultService.shared.saveClip(
                req,
                allowDuplicateOverride: allowDuplicate
            )
            await FocalClipReadingSession.recordSavedClip(filename: outcome.finalFilename)
            let targetBadge = outcome.isICloudBacked ? "已存入 iCloud Drive" : "已保存 Markdown"
            return .result(
                dialog: IntentDialog("\(targetBadge)：\(outcome.finalFilename)"),
                view: FocalClipSnippetCapsuleView(
                    statusIcon: "checkmark.icloud.fill",
                    isSuccess: true,
                    headline: "\(targetBadge) · \(outcome.title)",
                    subtitle: outcome.relativePath
                )
            )
        } catch let err as ClipVaultServiceError {
            return .result(
                dialog: IntentDialog("\(err.localizedDescription)"),
                view: FocalClipSnippetCapsuleView(
                    statusIcon: "doc.on.doc.fill",
                    isSuccess: false,
                    headline: "检测到重复摘录",
                    subtitle: err.localizedDescription
                )
            )
        }
    }
}

/// Opens Focal directly into the Markdown Clip Composer to add thoughts and tags.
struct FocalOpenClipComposerIntent: AppIntent {
    static let title: LocalizedStringResource = "打开 Focal 摘录面板写感想"
    static let description = IntentDescription("读取剪贴板并弹出 Focal 摘录编辑器，补充感想、标签后存入 iCloud。")
    static let openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult {
        if let url = FocalIntentRoutes.url(for: .clip(FocalClipRouteRequest(quickSave: false))) {
            await UIApplication.shared.open(url)
        }
        return .result()
    }
}

/// Compact system banner capsule rendered at the top of iOS when `FocalQuickClipClipboardIntent` runs.
struct FocalClipSnippetCapsuleView: View {
    let statusIcon: String
    let isSuccess: Bool
    let headline: String
    let subtitle: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: statusIcon)
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(isSuccess ? FocalColorPalette.statusDone.color : FocalColorPalette.statusBlocked.color)

            VStack(alignment: .leading, spacing: 3) {
                Text(headline)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text(subtitle)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}

/// Out-of-the-box Siri, Shortcuts, Action Button, and Back Tap registration for Focal Clip.
struct FocalAppShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: FocalQuickClipClipboardIntent(),
            phrases: [
                "用 \(.applicationName) 摘录剪贴板",
                "用 \(.applicationName) 保存为 Markdown",
            ],
            shortTitle: "一键摘录 MD",
            systemImageName: "doc.on.clipboard.fill"
        )
        AppShortcut(
            intent: FocalOpenClipComposerIntent(),
            phrases: [
                "用 \(.applicationName) 写摘录感想",
            ],
            shortTitle: "摘录并写感想",
            systemImageName: "square.and.pencil"
        )
    }
}
#endif
