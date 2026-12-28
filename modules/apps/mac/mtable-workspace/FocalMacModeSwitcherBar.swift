#if os(macOS)
import FocalDesign
import FocalVaultBridge
import MTableSurface
import MTableWorkbench
import SwiftUI

/// Composite desktop MTable workspace pane connecting the single top toolbar
/// directly to the virtualized `MTableSurfaceView` / multi-view canvas (zero intermediate
/// workbench bar), plus dismissible error banners, conditional batch bar, and footer.
struct FocalMacMTableWorkspacePane: View {
    @ObservedObject var controller: FocalMacMTableSessionController
    @ObservedObject var baselineController: FocalMacBaselineController
    var emptyStateActions = FocalMacEmptyStateActions()

    var body: some View {
        let projected = baselineController.buildFilteredProjection(
            snapshot: controller.renderedSnapshot,
            hierarchyContext: controller.hierarchyContext
        )
        let activeKind = controller.activeSheetDescriptor?.kind ?? FocalSheetKind.resolve(tableID: controller.activeTableID)
        let isTasksSheet = (activeKind == .tasks)
        let isContactsSheet = (activeKind == .contacts)
        let activeState = controller.sheetState(for: controller.activeTableID)
        let rawSnapshot = isTasksSheet
            ? projected.snapshot
            : (isContactsSheet ? controller.contactsSnapshot : (activeState?.snapshot ?? controller.activeSheetSnapshot ?? controller.renderedSnapshot))
        let rawHierarchy = isTasksSheet
            ? projected.hierarchyContext
            : HierarchyTreeRenderContext(isTreeMode: false, treeColumnIndex: 0, rowsByIndex: [:], collapsedRowIDs: [])
        let wbProjection = controller.projectActiveSheet(
            tableID: controller.activeTableID,
            baseSnapshot: rawSnapshot,
            baseHierarchy: rawHierarchy,
            isTasksSheet: isTasksSheet
        )
        let wbState = controller.activeWorkbenchState(for: controller.activeTableID)
        let activeRevision = (isTasksSheet
            ? controller.renderRevision
            : (isContactsSheet ? controller.contactsRenderRevision : (activeState?.renderRevision ?? controller.sheetRenderRevision)))
            &+ controller.workbenchController.stateRevision
        VStack(spacing: 0) {
            Group {
                if wbState.viewMode == .grid {
                    FocalMacTableHostView(
                        controller: controller,
                        snapshotOverride: wbProjection.snapshot,
                        hierarchyOverride: wbProjection.hierarchyContext,
                        baselineOverlay: (isTasksSheet && controller.mode == .projectEng) ? baselineController.overlayContext : nil,
                        overlayRevision: isTasksSheet ? baselineController.overlayRevision : 0,
                        sheetTab: isContactsSheet ? .contacts : .tasks,
                        revisionOverride: activeRevision,
                        widthMode: wbState.widthMode, tableStyle: wbState.tableStyle, activeTableID: controller.activeTableID,
                        groupHeadersOverride: wbProjection.groupHeadersByRowIndex
                    )
                } else {
                    FocalMacMultiViewHost(
                        controller: controller,
                        tableID: controller.activeTableID,
                        snapshot: wbProjection.snapshot,
                        viewMode: wbState.viewMode,
                        groupByColumnID: wbState.groupByColumnID,
                        isLocked: wbState.isLocked
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .top) {
                let err = controller.errorMessage ?? baselineController.errorMessage
                VStack(spacing: 6) {
                    if let error = err { errorBanner(text: error) { controller.dismissError(); baselineController.dismissError() } }
                    if isTasksSheet { FocalMacBatchActionBar(controller: controller, topPadding: err == nil ? 38 : 0) }
                }
            }
            .overlay {
                if isTasksSheet && controller.rowCount > 0 && wbProjection.snapshot.rowCount == 0 {
                    FocalMacMTableEmptyStateView(controller: controller, actions: emptyStateActions)
                }
            }
            if !wbState.isFocusMode {
                Divider()
                FocalMacSheetTabFooterBar(controller: controller, baselineStatusNote: controller.mode == .projectEng ? baselineController.statusNote : nil)
            }
        }
        .overlay(alignment: .topTrailing) {
            if wbState.isFocusMode {
                FocalMacFocusExitButton { controller.mutateActiveWorkbenchState { $0.isFocusMode = false } }
            }
        }
        .task(id: controller.activeVaultRootURL) {
            baselineController.attach(vaultRootURL: controller.activeVaultRootURL)
        }
        .onChange(of: controller.renderRevision) { _, _ in
            if baselineController.workbenchState.isComparing {
                baselineController.refreshActiveDiffIfComparing()
            }
        }
        .sheet(isPresented: $controller.isDeleteConfirmPresented) {
            FocalMacBatchDeleteConfirmSheet(controller: controller)
        }
        .sheet(isPresented: $baselineController.isCreateSheetPresented) {
            FocalMacCreateBaselineSheet(baselineController: baselineController) {
                await controller.reopenAfterBaselineMutation(note: "已创建里程碑基线并刷新句柄")
            }
        }
        .sheet(item: $baselineController.restoreTarget) { target in
            FocalMacRestoreBaselineSheet(
                baselineController: baselineController,
                target: target,
                syncCoordinator: controller.activeSyncCoordinator
            ) {
                await controller.reopenAfterBaselineMutation(note: "已安全回滚基线并刷新句柄")
            }
        }
    }

    private func errorBanner(text: String, onDismiss: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(FocalColorPalette.statusBlocked.color)
            Text(text).font(FocalTypography.caption).lineLimit(1)
            Spacer()
            Button("关闭", action: onDismiss).buttonStyle(.plain).font(FocalTypography.caption)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(.regularMaterial)
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(FocalColorPalette.statusBlocked.color.opacity(0.10)))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(FocalColorPalette.statusBlocked.color.opacity(0.28), lineWidth: 0.75))
        )
        .shadow(color: Color.black.opacity(0.12), radius: 10, y: 4)
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }
}

/// Compact capsule toggle switching between `lightList` and `projectEng` inside the main toolbar.
struct FocalMacModeSwitcherCapsule: View {
    @ObservedObject var controller: FocalMacMTableSessionController
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 2) {
                ForEach(FocalMacComplexityMode.allCases) { item in
                    modeCapsule(item)
                }
            }
            .padding(2)
            .background(
                Capsule(style: .continuous)
                    .fill(FocalColorPalette.surface(for: .tier1, scheme: colorScheme))
            )
            .help("切换轻量清单 / 项目工程视图模式")

            FocalMacViewModeSwitcherCapsule(controller: controller)

            if controller.currentReturnTarget != nil {
                FocalMacReturnTaskCapsule(controller: controller)
            }
        }
    }

    private func modeCapsule(_ item: FocalMacComplexityMode) -> some View {
        let isTasksActive = (controller.activeTableID == FocalMTableIdentifiers.primaryTableID)
        let isActive = (isTasksActive && controller.activeTasksViewID == item.viewID)
        return Button {
            controller.selectTasksView(item.viewID)
            if !isTasksActive {
                controller.switchSheet(to: FocalMTableIdentifiers.primaryTableID)
            }
        } label: {
            Label(item.title, systemImage: item.iconName)
                .font(isActive ? FocalTypography.caption.weight(.semibold) : FocalTypography.caption)
                .foregroundStyle(isActive ? FocalColorPalette.accent.color : FocalColorPalette.secondaryText.color)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(
                    Capsule(style: .continuous)
                        .fill(isActive ? FocalColorPalette.accent.color.opacity(colorScheme == .dark ? 0.22 : 0.13) : Color.clear)
                )
        }
        .buttonStyle(.plain)
    }
}

/// Compact baseline comparison and safe-rollback control hosted in the main toolbar (`projectEng` only).
struct FocalMacBaselineToolbarControl: View {
    @ObservedObject var controller: FocalMacMTableSessionController
    @ObservedObject var baselineController: FocalMacBaselineController

    var body: some View {
        if controller.mode == .projectEng {
            HStack(spacing: 6) {
                BaselineComparisonBarView(
                    state: baselineController.barState,
                    onCreateBaseline: { baselineController.presentCreateSheet() },
                    onSelectBaseline: { id in Task { await baselineController.selectBaseline(id: id) } },
                    onExitComparison: { baselineController.exitComparison() },
                    onToggleFilterChangedOnly: { baselineController.toggleFilterChangedRowsOnly() },
                    onToggleGhostRows: { baselineController.toggleGhostRows() },
                    onMountExternalPackage: { baselineController.mountExternalPackageInteractive() },
                    onTogglePin: { id in baselineController.togglePin(id: id) },
                    onRenameBaseline: { _ in baselineController.handleRenameUnsupported() },
                    onDeleteBaseline: { id in baselineController.deleteBaseline(id: id) },
                    onCopyGitTagCommand: { cmd in baselineController.copyGitTagCommand(cmd) }
                )
                if baselineController.workbenchState.isComparing {
                    Button {
                        baselineController.requestRestoreActiveOrLatest()
                    } label: {
                        Label("安全回滚", systemImage: "arrow.uturn.backward.circle")
                    }
                    .tint(.orange)
                    .help("将当前工程安全回滚到所选里程碑基线")
                }
            }
        }
    }
}

/// Toolbar button opening a lightweight zero-`.md` todo creation popover.
struct FocalMacQuickTodoButton: View {
    @ObservedObject var controller: FocalMacMTableSessionController
    @State private var isQuickAddOpen = false
    @State private var quickTodoTitle = ""

    var body: some View {
        Button {
            isQuickAddOpen = true
        } label: {
            Label("轻量待办", systemImage: "plus.circle")
        }
        .help("新建仅写入 focal.mtable 的轻量待办")
        .popover(isPresented: $isQuickAddOpen, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                Text("新建轻量待办（仅写 focal.mtable）")
                    .font(FocalTypography.caption.weight(.semibold))
                TextField("输入标题…", text: $quickTodoTitle)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 240)
                    .onSubmit(submitQuickTodo)
                HStack {
                    Spacer()
                    Button("取消") { isQuickAddOpen = false }
                        .keyboardShortcut(.cancelAction)
                    Button("添加", action: submitQuickTodo)
                        .buttonStyle(.borderedProminent)
                        .disabled(quickTodoTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(12)
        }
    }

    private func submitQuickTodo() {
        let title = quickTodoTitle
        quickTodoTitle = ""
        isQuickAddOpen = false
        Task { await controller.insertQuickTodo(title: title) }
    }
}
#endif
