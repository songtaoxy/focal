#if os(iOS)
import FocalCore
import FocalDesign
import SwiftUI

/// Renders the iOS Focus List from `MTableKernel` projections (with legacy snapshot fallback)
/// and opens `FocalRecordFormSheet` whenever any row is tapped.
struct iOSFocusTaskListSection: View {
    @ObservedObject var coordinator: AppCoordinator
    @ObservedObject var mtableSession: iOSFocalMTableSession
    @Environment(\.colorScheme) private var colorScheme
    @State private var quickTodoTitle = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if mtableSession.isReady {
                quickTodoBar
                if let err = mtableSession.lastError, !err.isEmpty {
                    SurfaceCard(tier: .tier2, padding: 10) {
                        Text(err).font(FocalTypography.caption).foregroundStyle(FocalColorPalette.statusBlocked.color)
                    }
                }
                if mtableSession.pendingICloudCount > 0 {
                    SurfaceCard(tier: .tier2, padding: 10) {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("\(mtableSession.pendingICloudCount) 份原文正在从 iCloud 下载，完成后自动刷新")
                                .font(FocalTypography.caption)
                                .foregroundStyle(FocalColorPalette.secondaryText.color)
                        }
                    }
                }
            }

            let visibleGroups = mtableSession.visibleGroups(includePrivate: coordinator.includePrivate, analyticsFilter: coordinator.activeAnalyticsFilter, fallbackReferenceDate: coordinator.analyticsReport?.referenceDate)
            if mtableSession.isReady && !mtableSession.allRows.isEmpty {
                mtableSummaryBar(summary: coordinator.activeAnalyticsFilter == nil ? mtableSession.summary : iOSFocalMTableSession.computeMetrics(for: visibleGroups.flatMap(\.items)))
                if visibleGroups.isEmpty {
                    SurfaceCard(tier: .tier1, padding: 18) {
                        Text("当前筛选条件下暂无可见任务。").font(FocalTypography.body).foregroundStyle(FocalColorPalette.secondaryText.color)
                    }
                } else {
                    ForEach(visibleGroups) { group in
                        mtableGroupCard(group)
                    }
                }
            } else {
                legacyFallbackSection
            }
        }
    }

    private var quickTodoBar: some View {
        SurfaceCard(tier: .tier1, padding: 10) {
            HStack(spacing: 8) {
                Image(systemName: "plus.circle")
                    .foregroundStyle(FocalColorPalette.accent.color)
                TextField("快速添加轻量待办（直存 focal.mtable）…", text: $quickTodoTitle)
                    .font(FocalTypography.body)
                    .submitLabel(.done)
                    .onSubmit(submitQuickTodo)
                if !quickTodoTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Button("添加", action: submitQuickTodo)
                        .font(FocalTypography.caption)
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                }
            }
        }
    }

    private func mtableSummaryBar(summary: iOSFocalProgressSummary) -> some View {
        SurfaceCard(tier: .tier1, padding: 14) {
            LeafRollupBar(
                estimatedMinutes: summary.estimatedMinutes,
                actualMinutes: summary.actualMinutes,
                completedCount: summary.doneCount,
                totalCount: summary.totalCount,
                label: "专注汇总",
                weightedProgressPercent: summary.weightedProgressPercent
            )
        }
    }

    private func mtableGroupCard(_ group: iOSFocalTaskGroup) -> some View {
        SurfaceCard(tier: .tier1, padding: 12) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text(group.title)
                        .font(FocalTypography.bodyMedium)
                        .foregroundStyle(FocalColorPalette.primaryText.color)
                    Spacer()
                    BorderlessPill(
                        text: "\(group.doneCount)/\(group.totalCount) · \(group.weightedProgressPercent)%",
                        tint: FocalColorPalette.accent.color,
                        isMonospacedNumeric: true,
                        horizontalPadding: 6,
                        verticalPadding: 2
                    )
                }
                ForEach(group.items) { row in
                    mtableRow(row)
                }
            }
        }
    }

    private func mtableRow(_ row: iOSFocalTaskRow) -> some View {
        let isHighlighted = mtableSession.activeDetailRowID == row.id && mtableSession.isDetailSheetPresented
        return HStack(spacing: 10) {
            TaskStatusGlyph(status: row.status, size: 20) { nextStatus in
                Task { await mtableSession.setRowStatus(rowID: row.id, to: nextStatus) }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title)
                    .font(FocalTypography.body)
                    .foregroundStyle(
                        row.status == .done || row.status == .canceled
                            ? FocalColorPalette.tertiaryText.color
                            : FocalColorPalette.primaryText.color
                    )
                    .strikethrough(row.status == .done || row.status == .canceled)
                mtableBadgeRow(for: row)
            }
            Spacer(minLength: 4)
            if row.isICloudDownloading {
                Image(systemName: "icloud.and.arrow.down")
                    .font(.caption)
                    .foregroundStyle(FocalColorPalette.statusDoing.color)
            }
            if row.isPrivate { BorderlessPill.tag("#private") }
        }
        .padding(6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isHighlighted ? FocalColorPalette.accent.color.opacity(colorScheme == .dark ? 0.18 : 0.12) : .clear)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            FocalHaptics.playSelectionTick()
            Task { await mtableSession.openDetail(for: row.id) }
        }
    }

    private func mtableBadgeRow(for row: iOSFocalTaskRow) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                if let priority = row.priority { BorderlessPill.priority(priority) }
                if row.progress > 0 {
                    BorderlessPill(
                        text: "\(row.progress)%",
                        tint: row.progress >= 100 ? FocalColorPalette.statusDone.color : FocalColorPalette.statusDoing.color,
                        isMonospacedNumeric: true, horizontalPadding: 5, verticalPadding: 1
                    )
                }
                if let due = row.due {
                    BorderlessPill(text: due, systemImage: "calendar", tint: FocalColorPalette.priorityP1.color, isMonospacedNumeric: true, horizontalPadding: 5, verticalPadding: 1)
                }
                if row.sourcePath == nil {
                    BorderlessPill(text: "轻量", tint: FocalColorPalette.neutralTag.color, horizontalPadding: 5, verticalPadding: 1)
                }
                if row.hasChildren {
                    BorderlessPill(text: "父项", tint: FocalColorPalette.localFence.color, horizontalPadding: 5, verticalPadding: 1)
                }
            }
        }
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private var legacyFallbackSection: some View {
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
        iOSProjectTreeSection(coordinator: coordinator, nodes: coordinator.projectHierarchy(for: allTasks))
        let projectTasks = coordinator.filteredTasksBySelectedProject(allTasks)
        let tasks: [TaskNode] = coordinator.activeAnalyticsFilter.map { filter in
            let parentIDs = Set(allTasks.compactMap(\.parentAnchorID))
            return projectTasks.filter { filter.matches(task: $0, isLeaf: !parentIDs.contains($0.anchorID), fallbackReferenceDate: coordinator.analyticsReport?.referenceDate) }
        } ?? projectTasks
        if tasks.isEmpty {
            SurfaceCard(tier: .tier1, padding: 18) {
                Text("当前视图暂无任务。").font(FocalTypography.body).foregroundStyle(FocalColorPalette.secondaryText.color)
            }
        } else {
            SurfaceCard(tier: .tier1, padding: 12) {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(tasks) { task in legacyTaskRow(task) }
                }
            }
        }
    }

    private func legacyTaskRow(_ task: TaskNode) -> some View {
        let isHighlighted = coordinator.highlightedTaskAnchor == task.anchorID
        return HStack(spacing: 10) {
            TaskStatusGlyph(status: task.status, size: 20) { nextStatus in
                Task { await coordinator.toggleTaskStatus(anchorID: task.anchorID, to: nextStatus) }
            }
            Text(task.title)
                .font(FocalTypography.body)
                .foregroundStyle(task.status == .done || task.status == .canceled ? FocalColorPalette.tertiaryText.color : FocalColorPalette.primaryText.color)
                .strikethrough(task.status == .done || task.status == .canceled)
            Spacer(minLength: 4)
            if task.meta.isPrivate { BorderlessPill.tag("#private") }
        }
        .padding(6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isHighlighted ? FocalColorPalette.accent.color.opacity(colorScheme == .dark ? 0.18 : 0.12) : .clear)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            FocalHaptics.playSelectionTick()
            coordinator.handleTaskSelectionChange(task.anchorID)
        }
    }

    private func submitQuickTodo() {
        let text = quickTodoTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        quickTodoTitle = ""
        Task { _ = await mtableSession.addLightweightTodo(title: text) }
    }
}
#endif
