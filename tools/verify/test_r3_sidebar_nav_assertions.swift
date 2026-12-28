import FocalCore
import FocalVaultBridge
import Foundation
import MTableKernel

private func expectNav(_ condition: @autoclosure () throws -> Bool, _ message: String) rethrows {
    if !(try condition()) {
        fputs("FAIL: \(message)\n", stderr)
        exit(1)
    }
}

@MainActor
func runSidebarNavigationAssertions() {
    let cols = FocalMTableSchemaBootstrap.tasksSchema.columns
    let sampleRows: [(id: RowID, rawCells: [ColumnID: String?])] = [
        (RowID("n1"), [FocalMTableColumns.title: "Inbox todo", FocalMTableColumns.status: "todo", FocalMTableColumns.sourceMD: "inbox/a--111111.md"]),
        (RowID("n2"), [FocalMTableColumns.title: "Inbox done", FocalMTableColumns.status: "done", FocalMTableColumns.sourceMD: "inbox/b--222222.md"]),
        (RowID("n3"), [FocalMTableColumns.title: "Inbox nested blocked", FocalMTableColumns.status: "blocked", FocalMTableColumns.projectRef: "inbox/sub"]),
        (RowID("n4"), [FocalMTableColumns.title: "Areas done", FocalMTableColumns.status: "done", FocalMTableColumns.sourceMD: "areas/work/c--333333.md"]),
        (RowID("n5"), [FocalMTableColumns.title: "Areas canceled", FocalMTableColumns.status: "canceled", FocalMTableColumns.sourceMD: "areas/work/d--444444.md"]),
    ]

    // viewSpec == nil && projectPath == "inbox" must match ALL statuses inside inbox (including done).
    let inboxContext = FocalSidebarFilterContext(
        viewSpec: nil,
        projectPath: "inbox",
        searchQuery: "",
        includePrivate: true
    )
    let matchedInboxIDs = sampleRows
        .filter { FocalSidebarFilterMatcher.matches(rawCells: $0.rawCells, context: inboxContext, fullColumns: cols) }
        .map(\.id.rawValue)
    expectNav(
        matchedInboxIDs == ["n1", "n2", "n3"],
        "project-only inbox filter must include todo/done/blocked in inbox and exclude areas (got \(matchedInboxIDs))"
    )

    // Global all-tasks preset must match every task across all projects and statuses.
    let allTasksContext = FocalSidebarFilterContext(
        viewSpec: .defaultAllTasks,
        projectPath: nil,
        searchQuery: "",
        includePrivate: true
    )
    let matchedAllIDs = sampleRows
        .filter { FocalSidebarFilterMatcher.matches(rawCells: $0.rawCells, context: allTasksContext, fullColumns: cols) }
        .map(\.id.rawValue)
    expectNav(
        matchedAllIDs == ["n1", "n2", "n3", "n4", "n5"],
        "all-tasks preset must match every row globally (got \(matchedAllIDs))"
    )

    // Global weekly-done preset badge scope (projectPath: nil) must match done rows across all projects.
    let doneContext = FocalSidebarFilterContext(
        viewSpec: .defaultWeeklyDone,
        projectPath: nil,
        searchQuery: "",
        includePrivate: true
    )
    let matchedDoneIDs = sampleRows
        .filter { FocalSidebarFilterMatcher.matches(rawCells: $0.rawCells, context: doneContext, fullColumns: cols) }
        .map(\.id.rawValue)
    expectNav(
        matchedDoneIDs == ["n2", "n4"],
        "weekly-done global context must match done rows in both inbox and areas (got \(matchedDoneIDs))"
    )

    // Task-level matcher parity for fallback counting when viewSpec == nil && projectPath == "inbox".
    let taskDone = TaskNode(
        anchorID: AnchorID(rawValue: "0a1b2c")!,
        projectPath: "inbox/done--0a1b2c.md",
        section: "",
        lineNumber: 1,
        status: .done,
        title: "Inbox done task",
        meta: InlineMeta(),
        rawLine: "- [x] Inbox done task ^0a1b2c"
    )
    let taskAreaDone = TaskNode(
        anchorID: AnchorID(rawValue: "0a1b2d")!,
        projectPath: "areas/work/done--0a1b2d.md",
        section: "",
        lineNumber: 1,
        status: .done,
        title: "Area done task",
        meta: InlineMeta(),
        rawLine: "- [x] Area done task ^0a1b2d"
    )
    expectNav(FocalSidebarFilterMatcher.matches(task: taskDone, context: inboxContext), "task matcher must keep done inbox task under project-only selection")
    expectNav(!FocalSidebarFilterMatcher.matches(task: taskAreaDone, context: inboxContext), "task matcher must exclude non-inbox task under inbox selection")
}
