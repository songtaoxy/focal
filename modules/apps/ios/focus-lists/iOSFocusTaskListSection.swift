#if os(iOS)
import FocalCore
import FocalDesign
import SwiftUI

/// Renders the active Focus List summary bar, project tree, and task rows on iOS.
struct iOSFocusTaskListSection: View {
    @ObservedObject var coordinator: AppCoordinator
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let snapshot = coordinator.snapshot,
               coordinator.selectedViewSpec?.showLeafRollup != false {
                SurfaceCard(tier: .tier1, padding: 14) {
                    LeafRollupBar(
                        estimatedMinutes: snapshot.totalRollup.estimatedMinutesSum,
                        actualMinutes: snapshot.totalRollup.actualMinutesSum,
                        completedCount: snapshot.totalRollup.doneLeafCount,
                        totalCount: snapshot.totalRollup.leafCount,
                        label: "专注汇总",
                        weightedProgressPercent: snapshot.totalRollup.weightedProgress
                    )
                }
            }

            let allTasks = coordinator.snapshot?.tasks ?? []
            iOSProjectTreeSection(
                coordinator: coordinator,
                nodes: coordinator.projectHierarchy(for: allTasks)
            )
            let tasks = coordinator.filteredTasksBySelectedProject(allTasks)
            if tasks.isEmpty {
                SurfaceCard(tier: .tier1, padding: 18) {
                    Text("当前视图暂无任务。")
                        .font(FocalTypography.body)
                        .foregroundStyle(FocalColorPalette.secondaryText.color)
                }
            } else {
                SurfaceCard(tier: .tier1, padding: 12) {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(tasks) { task in
                            taskRow(task)
                        }
                    }
                }
            }
        }
    }

    private func taskRow(_ task: TaskNode) -> some View {
        let isHighlighted = coordinator.highlightedTaskAnchor == task.anchorID
        return HStack(spacing: 10) {
            TaskStatusGlyph(status: task.status, size: 20) { nextStatus in
                Task {
                    await coordinator.toggleTaskStatus(anchorID: task.anchorID, to: nextStatus)
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(task.title)
                    .font(FocalTypography.body)
                    .foregroundStyle(
                        task.status == .done || task.status == .canceled
                            ? FocalColorPalette.tertiaryText.color
                            : FocalColorPalette.primaryText.color
                    )
                    .strikethrough(task.status == .done || task.status == .canceled)
                if hasBadges(for: task) {
                    badgeRow(for: task)
                }
            }
            Spacer(minLength: 4)
            if task.meta.isPrivate {
                BorderlessPill.tag("#private")
            }
        }
        .padding(6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(
                    isHighlighted
                        ? FocalColorPalette.accent.color.opacity(colorScheme == .dark ? 0.18 : 0.12)
                        : Color.clear
                )
        )
        .contentShape(Rectangle())
        .onTapGesture {
            FocalHaptics.playSelectionTick()
            coordinator.handleTaskSelectionChange(task.anchorID)
        }
    }

    private func hasBadges(for task: TaskNode) -> Bool {
        if task.meta.priority != nil { return true }
        guard let mgmt = task.meta.management else { return false }
        return nonEmpty(mgmt.code) != nil || mgmt.type != nil ||
            nonEmpty(mgmt.owner) != nil || mgmt.progress != nil || mgmt.risk != nil
    }

    private func badgeRow(for task: TaskNode) -> some View {
        let mgmt = task.meta.management
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                if let priority = task.meta.priority {
                    BorderlessPill.priority(priority)
                }
                if let code = nonEmpty(mgmt?.code) {
                    BorderlessPill(
                        text: code,
                        tint: FocalColorPalette.secondaryText.color,
                        isMonospacedNumeric: true,
                        horizontalPadding: 5,
                        verticalPadding: 1
                    )
                }
                if let type = mgmt?.type {
                    BorderlessPill(
                        text: type.rawValue,
                        tint: Self.typeTint(for: type),
                        horizontalPadding: 5,
                        verticalPadding: 1
                    )
                }
                if let owner = nonEmpty(mgmt?.owner) {
                    BorderlessPill(
                        text: owner,
                        tint: FocalColorPalette.tagColor(for: owner),
                        horizontalPadding: 5,
                        verticalPadding: 1
                    )
                }
                if let rawProgress = mgmt?.progress {
                    let value = TaskManagementMeta.clampProgress(rawProgress)
                    BorderlessPill(
                        text: "\(value)%",
                        tint: Self.progressTint(for: value, status: task.status),
                        isMonospacedNumeric: true,
                        horizontalPadding: 5,
                        verticalPadding: 1
                    )
                }
                if let risk = mgmt?.risk {
                    BorderlessPill(
                        text: risk.rawValue,
                        tint: Self.riskTint(for: risk),
                        horizontalPadding: 5,
                        verticalPadding: 1
                    )
                }
            }
        }
        .allowsHitTesting(false)
    }

    private func nonEmpty(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    private static func typeTint(for type: TaskKindType) -> Color {
        switch type {
        case .epic: return FocalColorPalette.privateFence.color
        case .milestone: return FocalColorPalette.priorityP1.color
        case .feature: return FocalColorPalette.statusDoing.color
        case .task: return FocalColorPalette.neutralTag.color
        case .bug: return FocalColorPalette.statusBlocked.color
        case .research: return FocalColorPalette.localFence.color
        case .ops: return FocalColorPalette.priorityP2.color
        case .meeting: return FocalColorPalette.secondaryText.color
        case .doc: return FocalColorPalette.statusDone.color
        }
    }

    private static func riskTint(for risk: RiskLevel) -> Color {
        switch risk {
        case .high: return FocalColorPalette.statusBlocked.color
        case .medium: return FocalColorPalette.priorityP1.color
        case .low: return FocalColorPalette.statusDone.color
        }
    }

    private static func progressTint(for progress: Int, status: TaskStatus) -> Color {
        if progress >= 100 { return FocalColorPalette.statusDone.color }
        if status == .blocked { return FocalColorPalette.statusBlocked.color }
        if status == .canceled { return FocalColorPalette.tertiaryText.color }
        return progress > 0 ? FocalColorPalette.statusDoing.color : FocalColorPalette.secondaryText.color
    }
}
#endif
