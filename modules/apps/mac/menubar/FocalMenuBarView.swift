#if os(macOS)
import FocalCore
import FocalDesign
import SwiftUI

/// Compact `MenuBarExtra` panel providing the `[-]` focus timer, Multi-Space switcher,
/// QuickHUD / Inbox Triage triggers, and 14-day cold-archive dry-run preview.
struct FocalMenuBarView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var coordinator: AppCoordinator
    @ObservedObject var timer: FocusTimerController
    let onOpenQuickHUD: () -> Void
    let onOpenInboxTriage: () -> Void
    let onOpenTodayView: () -> Void
    var onOpenDesktopClip: () -> Void = {}

    @State private var archiveSummary: ArchiveDryRunSummary = .empty
    @State private var isScanningArchive = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerSection
            timerSection
            spacesSection
            quickActionsSection
            MenuBarArchivePreviewCard(
                hasActiveSpace: coordinator.activeSpace != nil,
                summary: archiveSummary,
                isScanning: isScanningArchive,
                onRefresh: { Task { await refreshArchivePreview() } }
            )
        }
        .padding(14)
        .frame(width: 332)
        .background(FocalColorPalette.surface(for: .tier0, scheme: colorScheme))
        .task(id: coordinator.activeSpace?.id) {
            await refreshArchivePreview()
        }
    }

    private var headerSection: some View {
        HStack(spacing: 8) {
            Image(systemName: "scope")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(FocalColorPalette.accent.color)
            Text("Focal")
                .font(FocalTypography.sectionHeader)
                .foregroundStyle(FocalColorPalette.primaryText.color)
            Spacer()
            Text(coordinator.activeSpace?.name ?? "未打开仓库")
                .font(FocalTypography.caption)
                .foregroundStyle(FocalColorPalette.secondaryText.color)
                .lineLimit(1)
            SettingsLink {
                Image(systemName: "gearshape")
                    .font(.system(size: 12))
                    .foregroundStyle(FocalColorPalette.secondaryText.color)
            }
            .buttonStyle(.plain)
            .help("设置 (⌘,)")
        }
    }

    private var timerSection: some View {
        cardContainer {
            HStack {
                Label("专注计时 [-]", systemImage: "timer")
                    .font(FocalTypography.caption)
                    .foregroundStyle(FocalColorPalette.secondaryText.color)
                Spacer()
                if timer.activeAnchorID != nil {
                    Text(timer.isRunning ? "进行中" : "已暂停")
                        .font(FocalTypography.numericMicro)
                        .foregroundStyle(timer.isRunning ? FocalColorPalette.accent.color : FocalColorPalette.tertiaryText.color)
                }
            }
            if let anchorID = timer.activeAnchorID {
                activeTimerBody(anchorID: anchorID)
            } else {
                timerCandidatesBody
            }
            if let message = timer.lastCompletionMessage {
                Text(message).font(FocalTypography.numericMicro).foregroundStyle(FocalColorPalette.accent.color).lineLimit(2)
            }
            if let error = timer.errorMessage {
                Text(error).font(FocalTypography.numericMicro).foregroundStyle(FocalColorPalette.privateFence.color).lineLimit(2)
            }
        }
    }

    private func activeTimerBody(anchorID: AnchorID) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(timer.activeTaskTitle).font(FocalTypography.body).foregroundStyle(FocalColorPalette.primaryText.color).lineLimit(1)
            HStack(alignment: .firstTextBaseline) {
                Text(timer.formattedElapsed)
                    .font(.system(size: 24, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(FocalColorPalette.primaryText.color)
                Spacer()
                Text("^\(anchorID.rawValue)").font(FocalTypography.numericMicro).foregroundStyle(FocalColorPalette.tertiaryText.color)
            }
            HStack(spacing: 8) {
                Button {
                    withAnimation(FocalSprings.snappy) {
                        if timer.isRunning { timer.pause() } else { timer.resume(coordinator: coordinator) }
                    }
                } label: {
                    Label(timer.isRunning ? "暂停" : "继续", systemImage: timer.isRunning ? "pause.fill" : "play.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered).controlSize(.small)

                Button { Task { await timer.complete(coordinator: coordinator) } } label: {
                    Label("完成", systemImage: "checkmark.circle.fill").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent).controlSize(.small).disabled(timer.isCompleting)

                Button { withAnimation(FocalSprings.snappy) { timer.reset(coordinator: coordinator) } } label: {
                    Image(systemName: "arrow.counterclockwise")
                }
                .buttonStyle(.bordered).controlSize(.small).help("重置计时（不修改任务状态）")
            }
        }
    }

    private var timerCandidatesBody: some View {
        let candidates = Array(timer.activeDoingTasks(from: coordinator).prefix(3))
        return Group {
            if candidates.isEmpty {
                Text("当前视图暂无 [-] 进行中任务").font(FocalTypography.caption).foregroundStyle(FocalColorPalette.tertiaryText.color)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(candidates, id: \.anchorID) { task in
                        Button {
                            withAnimation(FocalSprings.snappy) {
                                timer.start(anchorID: task.anchorID, title: task.title, coordinator: coordinator)
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "play.circle").foregroundStyle(FocalColorPalette.accent.color)
                                Text(task.title).font(FocalTypography.caption).foregroundStyle(FocalColorPalette.primaryText.color).lineLimit(1)
                                Spacer()
                            }.padding(.vertical, 3)
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var spacesSection: some View {
        cardContainer {
            HStack {
                Label("Multi-Space 空间", systemImage: "square.stack.3d.up")
                    .font(FocalTypography.caption)
                    .foregroundStyle(FocalColorPalette.secondaryText.color)
                Spacer()
                Text("\(coordinator.registeredSpaces.count)")
                    .font(FocalTypography.numericMicro)
                    .monospacedDigit()
                    .foregroundStyle(FocalColorPalette.tertiaryText.color)
            }
            if coordinator.registeredSpaces.isEmpty {
                Text("尚未注册多空间，打开仓库后自动显示").font(FocalTypography.caption).foregroundStyle(FocalColorPalette.tertiaryText.color)
            } else {
                VStack(spacing: 4) {
                    ForEach(coordinator.registeredSpaces, id: \.id) { space in
                        spaceRow(space)
                    }
                }
            }
        }
    }

    private func spaceRow(_ space: SpaceDescriptor) -> some View {
        let isActive = coordinator.activeSpace?.id == space.id
        let pendingCount = coordinator.backgroundSpaceChanges.filter { $0.spaceID == space.id }.count
        return Button {
            guard !isActive else { return }
            Task { await coordinator.switchToSpace(id: space.id) }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: isActive ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 11))
                    .foregroundStyle(isActive ? FocalColorPalette.accent.color : FocalColorPalette.tertiaryText.color)
                Text(space.name).font(FocalTypography.caption).foregroundStyle(FocalColorPalette.primaryText.color).lineLimit(1)
                Spacer()
                if pendingCount > 0 {
                    Text("\(pendingCount)").font(FocalTypography.numericMicro).monospacedDigit().foregroundStyle(FocalColorPalette.accent.color)
                }
            }
            .padding(.vertical, 3).padding(.horizontal, 6)
            .background(
                RoundedRectangle(cornerRadius: FocalSurfaceTokens.pillCornerRadius, style: .continuous)
                    .fill(isActive ? FocalColorPalette.surface(for: .tier2, scheme: colorScheme) : Color.clear)
            )
        }.buttonStyle(.plain)
    }

    private var quickActionsSection: some View {
        HStack(spacing: 6) {
            Button(action: onOpenQuickHUD) { Label("QuickHUD", systemImage: "bolt.fill").frame(maxWidth: .infinity) }
                .buttonStyle(.bordered).controlSize(.small)
            Button(action: onOpenDesktopClip) { Label("剪藏", systemImage: "doc.on.clipboard").frame(maxWidth: .infinity) }
                .buttonStyle(.bordered).controlSize(.small).help("触发桌面剪藏 (⌥⇧S)")
            Button(action: onOpenInboxTriage) { Label("分拣", systemImage: "sparkles.rectangle.stack").frame(maxWidth: .infinity) }
                .buttonStyle(.bordered).controlSize(.small)
            Button(action: onOpenTodayView) { Image(systemName: "sun.max") }
                .buttonStyle(.bordered).controlSize(.small).help("打开今日视图 (focal://view/today)")
        }
    }

    private func cardContainer<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: FocalSurfaceTokens.cardCornerRadius, style: .continuous)
        return VStack(alignment: .leading, spacing: 8) { content() }
            .padding(10)
            .background(shape.fill(FocalColorPalette.surface(for: .tier1, scheme: colorScheme)))
            .overlay(
                shape.strokeBorder(
                    FocalColorPalette.subtleBorder.color.opacity(colorScheme == .dark ? 0.85 : 0.65),
                    lineWidth: FocalSurfaceTokens.darkTopHairlineWidth
                )
            )
    }

    private func refreshArchivePreview() async {
        guard let space = coordinator.activeSpace else { archiveSummary = .empty; return }
        isScanningArchive = true
        defer { isScanningArchive = false }
        archiveSummary = await ArchiveDryRunScanner.scan(repoPath: space.repoPath)
    }
}
#endif
