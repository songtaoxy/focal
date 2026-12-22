#if os(macOS)
import FocalCore
import FocalDesign
import SwiftUI

/// Clickable header pill distinguishing uninitialized directories from corrupt/duplicate view configs.
struct MacViewIssuesBanner: View {
    @ObservedObject var coordinator: AppCoordinator
    @Environment(\.colorScheme) private var colorScheme
    @State private var isPopoverPresented: Bool = false

    var body: some View {
        let issues = coordinator.viewLoadIssues
        let isMissingOnly = issues.isMissingViewsDirectoryOnly
        let pillText = isMissingOnly
            ? "未初始化视图目录（首次打开）"
            : "视图配置隔离异常 \(issues.count)"
        let pillIcon = isMissingOnly ? "folder.badge.plus" : "exclamationmark.circle"
        let pillTint = isMissingOnly
            ? FocalColorPalette.accent.color
            : FocalColorPalette.priorityP1.color

        Button {
            isPopoverPresented.toggle()
        } label: {
            BorderlessPill(
                text: pillText,
                systemImage: pillIcon,
                tint: pillTint,
                isMonospacedNumeric: !isMissingOnly
            )
        }
        .buttonStyle(.plain)
        .help(isMissingOnly ? "点击初始化标准路径 C 目录（inbox/、areas/、archive/、views/）" : "点击查看视图配置异常明细")
        .popover(isPresented: $isPopoverPresented, arrowEdge: .bottom) {
            popoverContent(issues: issues, isMissingOnly: isMissingOnly)
        }
    }

    private func popoverContent(issues: [ViewSpecLoadIssue], isMissingOnly: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: isMissingOnly ? "folder.badge.plus" : "exclamationmark.triangle.fill")
                    .foregroundStyle(isMissingOnly ? FocalColorPalette.accent.color : FocalColorPalette.priorityP1.color)
                Text(isMissingOnly ? "尚未初始化 views/ 视图目录" : "视图配置隔离异常明细")
                    .font(FocalTypography.sectionHeader)
                    .foregroundStyle(FocalColorPalette.primaryText.color)
            }

            Text(
                isMissingOnly
                    ? "当前打开的是普通目录，尚未包含 views/*.json 预设文件，暂时使用内置默认视图。"
                    : "已隔离损坏或重复 ID 的视图文件，其余正常预设与内置兜底视图不受影响。"
            )
            .font(FocalTypography.caption)
            .foregroundStyle(FocalColorPalette.secondaryText.color)
            .fixedSize(horizontal: false, vertical: true)

            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(issues.enumerated()), id: \.offset) { _, issue in
                        issueRow(issue)
                    }
                }
            }
            .frame(maxHeight: 220)

            Text("「初始化工作区」会幂等创建缺失的 inbox/、areas/、archive/ 目录与标准 views/*.json 预设，不会覆盖已有文件，并保留历史 inbox.md 只读兼容。")
                .font(FocalTypography.caption)
                .foregroundStyle(FocalColorPalette.tertiaryText.color)
                .fixedSize(horizontal: false, vertical: true)

            Divider()

            HStack(spacing: 8) {
                Button {
                    Task {
                        await coordinator.initializeWorkspace()
                        if coordinator.viewLoadIssues.isEmpty {
                            isPopoverPresented = false
                        }
                    }
                } label: {
                    Label("初始化工作区", systemImage: "wand.and.stars")
                }
                .buttonStyle(.borderedProminent)
                .disabled(coordinator.isLoading)

                Button {
                    Task {
                        await coordinator.reloadWorkspaceConfiguration()
                        if coordinator.viewLoadIssues.isEmpty {
                            isPopoverPresented = false
                        }
                    }
                } label: {
                    Label("重新加载", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .disabled(coordinator.isLoading)

                if coordinator.isLoading {
                    ProgressView().controlSize(.small)
                }
                Spacer()
            }
        }
        .padding(14)
        .frame(width: 390)
    }

    private func issueRow(_ issue: ViewSpecLoadIssue) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(Self.categoryLabel(for: issue.kind))
                    .font(FocalTypography.caption)
                    .foregroundStyle(
                        issue.kind == .missingViewsDirectory
                            ? FocalColorPalette.accent.color
                            : FocalColorPalette.priorityP1.color
                    )
                Text(issue.fileName)
                    .font(FocalTypography.bodyMedium)
                    .foregroundStyle(FocalColorPalette.primaryText.color)
                    .lineLimit(1)
                Spacer()
            }
            Text(issue.reason)
                .font(FocalTypography.caption)
                .foregroundStyle(FocalColorPalette.secondaryText.color)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(FocalColorPalette.surface(for: .tier1, scheme: colorScheme))
        )
        .help(issue.filePath)
    }

    private static func categoryLabel(for kind: ViewSpecLoadIssueKind) -> String {
        switch kind {
        case .missingViewsDirectory: return "缺少 views/"
        case .unreadableDirectory: return "目录不可读"
        case .unreadableFile: return "文件不可读"
        case .invalidSpec: return "JSON 损坏/无效"
        case .duplicateViewID: return "视图 ID 重复"
        }
    }
}
#endif
