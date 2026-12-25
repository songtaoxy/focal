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
                        label: "专注汇总"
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
                if let priority = task.meta.priority {
                    BorderlessPill.priority(priority)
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
}
#endif
