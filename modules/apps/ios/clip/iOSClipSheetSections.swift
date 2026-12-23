#if os(iOS)
import FocalCore
import FocalDesign
import SwiftUI

/// Modular subcards for `iOSClipCaptureSheet` keeping each view file well under the 250-line charter cap.
struct iOSClipStorageHeaderCard: View {
    @ObservedObject var controller: iOSClipCapsuleController
    let previewPath: String
    let onSelectFolder: () -> Void

    var body: some View {
        SurfaceCard(tier: .tier1, padding: 12) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    BorderlessPill(
                        text: controller.storageLocation?.kind.badgeTitle ?? "iCloud Drive",
                        systemImage: "icloud.and.arrow.up.fill",
                        tint: FocalColorPalette.accent.color
                    )
                    Spacer()
                    Button("切换 iCloud 目录") {
                        FocalHaptics.playSelectionTick()
                        onSelectFolder()
                    }
                    .font(FocalTypography.caption)
                }

                Text("\(controller.storageLocation?.displayPath ?? "iCloud Drive/Focal/Clips")/\(previewPath)")
                    .font(FocalTypography.caption.monospacedDigit())
                    .foregroundStyle(FocalColorPalette.secondaryText.color)
                    .lineLimit(2)

                Toggle(isOn: Binding(
                    get: { controller.isReadingLiveActivityActive },
                    set: { enabled in
                        Task {
                            await FocalClipReadingSession.setEnabled(enabled)
                            controller.isReadingLiveActivityActive = FocalClipReadingSession.isActive
                        }
                    }
                )) {
                    Label("灵动岛常驻摘录胶囊（阅读模式）", systemImage: "capsule.portrait")
                        .font(FocalTypography.caption)
                }
            }
        }
    }
}

struct iOSClipDuplicateWarningCard: View {
    let match: ClipDuplicateMatch
    let onSaveAnyway: () -> Void

    var body: some View {
        SurfaceCard(tier: .tier2, padding: 12) {
            VStack(alignment: .leading, spacing: 8) {
                Label(match.kind.reasonDescription, systemImage: "doc.on.doc.fill")
                    .font(FocalTypography.caption)
                    .foregroundStyle(FocalColorPalette.statusBlocked.color)
                Text("已有文件：\(match.entry.relativePath)")
                    .font(FocalTypography.caption.monospacedDigit())
                    .foregroundStyle(FocalColorPalette.secondaryText.color)
                Button("仍要另存为新文件") {
                    FocalHaptics.play(.softImpact)
                    onSaveAnyway()
                }
                .font(FocalTypography.caption)
                .buttonStyle(.borderedProminent)
            }
        }
    }
}

struct iOSClipMetadataOptionsCard: View {
    @Binding var draft: ClipDraftRequest
    @Binding var alsoCreateInboxTask: Bool
    let canMirrorToInbox: Bool

    var body: some View {
        SurfaceCard(tier: .tier1, padding: 12) {
            VStack(alignment: .leading, spacing: 10) {
                TextField("自定义标题（留空自动从正文首行提取）", text: $draft.title)
                    .font(FocalTypography.body)
                Divider()
                TextField("标签（逗号分隔，如 ai, 架构, 读书）", text: $draft.tags)
                    .font(FocalTypography.caption)
                Divider()
                TextField("来源链接 URL（可选）", text: $draft.sourceUrl)
                    .font(FocalTypography.caption)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                Divider()
                Picker("目录归档模式", selection: $draft.dirMode) {
                    ForEach(ClipDirectoryMode.allCases, id: \.self) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .font(FocalTypography.caption)

                Toggle("正文包裹为 Markdown 引用 (> )", isOn: $draft.quoteExcerpt)
                    .font(FocalTypography.caption)

                if canMirrorToInbox {
                    Toggle("同时生成 Focal 待办入箱 (inbox/)", isOn: $alsoCreateInboxTask)
                        .font(FocalTypography.caption)
                }
            }
        }
    }
}
#endif
