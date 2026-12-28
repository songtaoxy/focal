import FocalCore
import FocalVaultBridge
import Foundation
import MTableKernel
import MTableMacWorkbench
import MTableWorkbench

private func expectP3(_ condition: @autoclosure () throws -> Bool, _ message: String) rethrows {
    if !(try condition()) {
        fputs("FAIL: \(message)\n", stderr)
        exit(1)
    }
}

@MainActor
func runR3P3Assertions(
    coord: VaultSyncCoordinator,
    session: FocalMacMTableSessionController,
    groupProj: FocalMacMTableProjectionBuilder.Output,
    sampleRows: [(id: RowID, rawCells: [ColumnID: String?])]
) async throws {
    let tid = FocalMTableIdentifiers.primaryTableID
    let prevMode = session.mode
    let prevSidebar = session.sidebarFilterContext

    // 1. Today Focus has no implicit grouping (P1 regression)
    session.syncSidebarContext(viewSpec: .defaultAllTasks, projectPath: nil, searchQuery: "", includePrivate: true)
    session.workbenchController.updateWorkbenchState(for: tid) { $0.groupByColumnID = FocalMTableColumns.status }
    session.notifyWorkbenchChanged(for: tid)
    expectP3(session.workbenchController.workbenchState(for: tid).groupByColumnID == FocalMTableColumns.status, "precondition: groupBy status active")
    session.syncSidebarContext(viewSpec: .defaultTodayFocus, projectPath: nil, searchQuery: "", includePrivate: true)
    expectP3(session.workbenchController.workbenchState(for: tid).groupByColumnID == nil, "today-focus must clear groupByColumnID to nil")
    expectP3(session.groupHeadersByRowIndex.isEmpty, "today-focus must render zero group headers")

    let prioritySpec = ViewSpec(id: "legacy-prio", title: "Legacy Priority", groupBy: .priority, columns: ["title"])
    let ungroupedCtx = FocalSidebarFilterContext(viewSpec: prioritySpec, projectPath: nil, searchQuery: "", includePrivate: true)
    var ungroupedWB = TableWorkbenchState()
    ungroupedWB.groupByColumnID = nil
    let ungroupedProj = FocalMacMTableProjectionBuilder.build(
        rows: sampleRows,
        mode: .lightList,
        collapsedRowIDs: [],
        revision: 901,
        workbenchState: ungroupedWB,
        sidebarContext: ungroupedCtx
    )
    expectP3(ungroupedProj.groupHeadersByRowIndex.isEmpty, "projection must not implicitly group by sidebarContext.viewSpec.groupBy when state.groupByColumnID is nil")

    // 2. Built-in view toggling parent_id column visibility takes effect immediately (P2 regression)
    session.syncSidebarContext(viewSpec: prevSidebar.viewSpec, projectPath: prevSidebar.projectPath, searchQuery: prevSidebar.searchQuery, includePrivate: prevSidebar.includePrivate)
    session.switchMode(.lightList)
    expectP3(!FocalMacComplexityMode.lightList.visibleColumnIDs.contains(FocalMTableColumns.parentID), "precondition: lightList default hides parent_id")
    expectP3(!session.renderedSnapshot.schema.columns.contains(where: { $0.id == FocalMTableColumns.parentID }), "lightList initial snapshot must hide parent_id")

    let currentState = session.workbenchController.workbenchState(for: tid)
    let shownHidden = currentState.hiddenColumnIDs.subtracting([FocalMTableColumns.parentID])
    session.setColumnsVisibilityAndOrder(hiddenIDs: shownHidden, columnOrder: currentState.columnOrder, for: tid)
    expectP3(session.renderedSnapshot.schema.columns.contains(where: { $0.id == FocalMTableColumns.parentID }), "unhiding parent_id in lightList must show it immediately")

    let reHidden = shownHidden.union([FocalMTableColumns.parentID])
    session.setColumnsVisibilityAndOrder(hiddenIDs: reHidden, columnOrder: currentState.columnOrder, for: tid)
    expectP3(!session.renderedSnapshot.schema.columns.contains(where: { $0.id == FocalMTableColumns.parentID }), "hiding parent_id in lightList must hide it immediately")
    session.switchMode(prevMode)

    // 3. Grouped projections emit zero add-record footer rows (P3 cleanup)
    expectP3(!groupProj.groupHeadersByRowIndex.isEmpty, "precondition: groupProj has group headers")
    expectP3(groupProj.groupHeadersByRowIndex.values.allSatisfy { !$0.isAddRecordFooter }, "grouped projection must not emit isAddRecordFooter rows")
    session.workbenchController.updateWorkbenchState(for: tid) { $0.groupByColumnID = FocalMTableColumns.status }
    session.notifyWorkbenchChanged(for: tid)
    expectP3(!session.groupHeadersByRowIndex.isEmpty, "session grouped state must emit group headers")
    expectP3(session.groupHeadersByRowIndex.values.allSatisfy { !$0.isAddRecordFooter }, "session grouped state must not emit isAddRecordFooter rows")
    session.workbenchController.updateWorkbenchState(for: tid) { $0.groupByColumnID = nil }
    session.notifyWorkbenchChanged(for: tid)

    // 4. Batch add child task title resolver & accessory defaults
    let accessory = FocalMacSubtaskBatchAccessory()
    expectP3(accessory.stepper.integerValue == 1 && accessory.stepper.minValue == 1 && accessory.stepper.maxValue == 50, "batch subtask stepper must default to 1 with range 1...50")
    expectP3(FocalMacSubtaskBatchSupport.resolveSubtaskTitles(rawText: "子任务", count: 1) == ["子任务"], "single line count=1 keeps plain title")
    expectP3(FocalMacSubtaskBatchSupport.resolveSubtaskTitles(rawText: "子任务", count: 3) == ["子任务 1", "子任务 2", "子任务 3"], "single line count=3 auto-numbers titles")
    let clamped = FocalMacSubtaskBatchSupport.resolveSubtaskTitles(rawText: "批量", count: 99)
    expectP3(clamped.count == 50 && clamped.first == "批量 1" && clamped.last == "批量 50", "single line count must clamp to 50")
    let multi = FocalMacSubtaskBatchSupport.resolveSubtaskTitles(rawText: "  设计稿 \n\n 接口联调 \n 提测 ", count: 5)
    expectP3(multi == ["设计稿", "接口联调", "提测"], "multi-line input must create 1 per non-empty line and ignore count")
    expectP3(FocalMacSubtaskBatchSupport.resolveSubtaskTitles(rawText: "  \n  ", count: 3).isEmpty, "blank input must yield empty titles")

    // 5. Batch add child task persistence, parent_id link & auto-expand
    let parentID = try await coord.insertLightweightTodo(title: "批量子任务父节点")
    _ = try await coord.insertLightweightTodo(title: "初始子项", extraCells: [FocalMTableColumns.parentID: parentID.rawValue])
    await session.reloadFromStore(coord)
    let parentUID = session.rawValue(rowID: parentID, columnID: FocalMTableColumns.uid)
    let expectedParentToken = parentUID.isEmpty ? parentID.rawValue : parentUID
    if !session.collapsedRowIDs.contains(parentID) { session.toggleCollapse(rowID: parentID) }
    expectP3(session.collapsedRowIDs.contains(parentID), "precondition: parent row collapsed")

    let numberedTitles = FocalMacSubtaskBatchSupport.resolveSubtaskTitles(rawText: "调研项", count: 3)
    let createdNumbered = await FocalMacSubtaskBatchSupport.createBatchSubtasks(titles: numberedTitles, parentRowID: parentID, controller: session)
    expectP3(createdNumbered.count == 3, "batch create must insert 3 numbered child rows")
    expectP3(!session.collapsedRowIDs.contains(parentID), "batch create must auto-expand collapsed parent row")
    expectP3(session.lastSyncNote == "已批量新增 3 条子任务", "batch create must update lastSyncNote")
    for (idx, childID) in createdNumbered.enumerated() {
        expectP3(session.rawValue(rowID: childID, columnID: FocalMTableColumns.parentID) == expectedParentToken, "child \(idx + 1) must link to parent_id")
        expectP3(session.rawValue(rowID: childID, columnID: FocalMTableColumns.title) == "调研项 \(idx + 1)", "child \(idx + 1) title mismatch")
    }

    let multiTitles = FocalMacSubtaskBatchSupport.resolveSubtaskTitles(rawText: "编写单测\n补齐文档", count: 1)
    let createdMulti = await FocalMacSubtaskBatchSupport.createBatchSubtasks(titles: multiTitles, parentRowID: parentID, controller: session)
    expectP3(createdMulti.count == 2, "batch create must insert 2 multi-line child rows")
    for (idx, childID) in createdMulti.enumerated() {
        expectP3(session.rawValue(rowID: childID, columnID: FocalMTableColumns.parentID) == expectedParentToken, "multi-line child \(idx + 1) must link to parent_id")
    }
    session.syncSidebarContext(viewSpec: prevSidebar.viewSpec, projectPath: prevSidebar.projectPath, searchQuery: prevSidebar.searchQuery, includePrivate: prevSidebar.includePrivate)
}
