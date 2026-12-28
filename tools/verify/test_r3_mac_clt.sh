#!/usr/bin/env bash
set -euo pipefail

# Lightweight CLT regression harness for Focal v4.0 R3 (F05-F06):
# lightweight zero-.md todos, dual-mode presets, lazy source .md creation,
# VellumLite lossless YAML editing, missing external tool fallback, and bookmark sidecar.
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
BUILD_ROOT="${REPO_ROOT}/ops/.generated/clt-build/debug"
MODULES_OUT="${BUILD_ROOT}/modules"

for mod in FocalCore FocalVaultBridge MTableKernel MTableLayout MTableSurface MTableWorkbench MTableMacWorkbench VellumKernel VellumDesign VellumLite; do
  if [ ! -f "${MODULES_OUT}/${mod}.swiftmodule" ]; then
    echo "Error: missing ${mod}.swiftmodule in ${MODULES_OUT}. Run bash ops/release/build_mac_app_clt.sh debug first." >&2
    exit 1
  fi
done

WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT

cat > "${WORK_DIR}/main.swift" <<'SWIFT'
import AppKit
import Foundation
import FocalCore
import FocalDesign
import FocalVaultBridge
import MTableKernel
import MTableLayout
import MTableMacWorkbench
import MTableSurface
import MTableWorkbench
import VellumKernel
import VellumLite

func expect(_ condition: @autoclosure () throws -> Bool, _ message: String) rethrows {
    if !(try condition()) {
        fputs("FAIL: \(message)\n", stderr)
        exit(1)
    }
}

func countMarkdownFiles(in root: URL) -> Int {
    guard let en = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else {
        return 0
    }
    var count = 0
    for case let url as URL in en {
        if url.lastPathComponent == FocalMTableIdentifiers.packageDirectoryName { en.skipDescendants(); continue }
        if url.pathExtension.lowercased() == "md" { count += 1 }
    }
    return count
}

@MainActor
func runAll() async throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("focal-r3-mac-test-\(UUID().uuidString)")
    let sidecarRoot = fm.temporaryDirectory.appendingPathComponent("focal-r3-sidecar-\(UUID().uuidString)")
    defer {
        try? fm.removeItem(at: root)
        try? fm.removeItem(at: sidecarRoot)
    }
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    let sidecarPolicy = SidecarLocationPolicy.forHost(
        appIdentifier: "com.focal.app.r3test",
        applicationSupportRootURL: sidecarRoot.appendingPathComponent("AppSupport"),
        cachesRootURL: sidecarRoot.appendingPathComponent("Caches")
    )

    // 1. Lightweight todo creates 0 empty .md files
    let coord = try await VaultSyncCoordinator.open(vaultRootURL: root, sidecarPolicy: sidecarPolicy)
    let todoRowID = try await coord.insertLightweightTodo(title: "买咖啡")
    expect(countMarkdownFiles(in: root) == 0, "lightweight todo must create 0 .md files")

    let snap = await coord.store.snapshot
    let storedRows = LegacyPackageReader.snapshotRows(snap)
    let todoRow = storedRows.first(where: { $0.id == todoRowID })
    expect(todoRow != nil, "inserted lightweight todo row must exist in focal.mtable")
    expect(((todoRow?.rawCells[FocalMTableColumns.sourceMD] ?? nil) ?? "").isEmpty, "lightweight todo col_source_md must be empty")

    // 2. Dual-mode complexity preset switching + parent_id folding + weighted rollup
    let childRowID = try await coord.insertLightweightTodo(
        title: "调研豆种",
        status: "done",
        extraCells: [
            FocalMTableColumns.parentID: todoRowID.rawValue,
            FocalMTableColumns.progress: "100",
            FocalMTableColumns.weight: "3"
        ]
    )
    let rowsAfterChild = LegacyPackageReader.snapshotRows(await coord.store.snapshot)
    let lightProj = FocalMacMTableProjectionBuilder.build(rows: rowsAfterChild, mode: .lightList, collapsedRowIDs: [], revision: 1)
    let engProj = FocalMacMTableProjectionBuilder.build(rows: rowsAfterChild, mode: .projectEng, collapsedRowIDs: [], revision: 2)
    expect(FocalMacComplexityMode.lightList.viewID == FocalMTableIdentifiers.lightListViewID, "lightList viewID mismatch")
    expect(FocalMacComplexityMode.projectEng.viewID == FocalMTableIdentifiers.projectEngineeringViewID, "projectEng viewID mismatch")
    expect(lightProj.snapshot.schema.columns.count < engProj.snapshot.schema.columns.count, "lightList must expose fewer columns than projectEng")
    expect(lightProj.snapshot.rowCount == 2, "unfolded tree must show parent + child")
    expect(lightProj.childIDsByParent[todoRowID] == [childRowID], "child lookup must track parent_id")
    let foldedProj = FocalMacMTableProjectionBuilder.build(rows: rowsAfterChild, mode: .lightList, collapsedRowIDs: [todoRowID], revision: 3)
    expect(foldedProj.summary.collapsedCount == 1 && foldedProj.hierarchyContext.collapsedRowIDs.contains(todoRowID), "collapsing parent must record collapsed state")
    expect(engProj.summary.doneCount == 1 && engProj.summary.weightedProgress > 0, "weighted progress rollup must reflect completed child")
    let displayedParent = engProj.snapshot.cell(rowID: childRowID, columnID: FocalMTableColumns.parentID)?.displayText() ?? ""
    expect(displayedParent.contains("买咖啡") && displayedParent.contains("("), "parent_id projection must format as friendly 'title (ID)'")
    expect(engProj.usesTextFallbackForUID == false, "standard uniqueID rows must keep native uniqueID column")
    expect(FocalMacMTableProjectionBuilder.isLegacyCrockfordID("0a1b2d") == true, "6-char Crockford ID must be recognized")
    expect(FocalMacMTableProjectionBuilder.isLegacyCrockfordID("bad!id") == false, "invalid string must not match legacy Crockford ID")
    let legacyRowID = RowID("legacy-1")
    let legacyProj = FocalMacMTableProjectionBuilder.build(
        rows: [(id: legacyRowID, rawCells: [FocalMTableColumns.uid: "0a1b2d", FocalMTableColumns.title: "旧任务", FocalMTableColumns.status: "todo"])],
        mode: .projectEng, collapsedRowIDs: [], revision: 4
    )
    expect(legacyProj.usesTextFallbackForUID == true, "legacy 6-char Crockford ID must activate text fallback to suppress warning")
    let projectedUIDCol = legacyProj.snapshot.schema.columns.first { $0.id == FocalMTableColumns.uid }
    expect(projectedUIDCol?.typeID == .text && projectedUIDCol?.isReadOnly == true, "legacy uid fallback column must be read-only text")

    // 2b. DAG anti-cycle & tree depth candidate filtering for parent_id / depends_on pickers
    let rRoot = RowID("r-root"), rChild = RowID("r-child"), rGrand = RowID("r-grand"), rOther = RowID("r-other")
    let dagRows: [(id: RowID, rawCells: [ColumnID: String?])] = [
        (id: rRoot, rawCells: [FocalMTableColumns.uid: "u11111", FocalMTableColumns.code: "FCL-1", FocalMTableColumns.title: "根节点", FocalMTableColumns.status: "doing"]),
        (id: rChild, rawCells: [FocalMTableColumns.uid: "u22222", FocalMTableColumns.code: "FCL-2", FocalMTableColumns.title: "子节点", FocalMTableColumns.parentID: "u11111", FocalMTableColumns.dependsOn: "u44444", FocalMTableColumns.status: "todo"]),
        (id: rGrand, rawCells: [FocalMTableColumns.uid: "u33333", FocalMTableColumns.code: "FCL-3", FocalMTableColumns.title: "孙节点", FocalMTableColumns.parentID: "u22222", FocalMTableColumns.status: "blocked"]),
        (id: rOther, rawCells: [FocalMTableColumns.uid: "u44444", FocalMTableColumns.code: "FCL-4", FocalMTableColumns.title: "独立节点", FocalMTableColumns.status: "done"])
    ]
    let parentCandidatesForRoot = FocalTaskReferencePickerModel.buildCandidates(rows: dagRows, excludingRowID: rRoot, excludeDescendants: true)
    expect(parentCandidatesForRoot.map(\.rowID) == [rOther], "parent picker for root must exclude self and all descendants")
    let parentCandidatesForOther = FocalTaskReferencePickerModel.buildCandidates(rows: dagRows, excludingRowID: rOther, excludeDescendants: true)
    expect(parentCandidatesForOther.map(\.depth) == [0, 1, 2], "candidates must preserve DFS tree depth indentation")
    expect(FocalTaskReferencePickerModel.filter(candidates: parentCandidatesForOther, query: "FCL-3").map(\.rowID) == [rGrand], "fuzzy search must match task code")
    expect(FocalTaskReferencePickerModel.filter(candidates: parentCandidatesForOther, query: "u22222").map(\.rowID) == [rChild], "fuzzy search must match uid")
    let depCandidatesForOther = FocalTaskReferencePickerModel.buildCandidates(rows: dagRows, excludingRowID: rOther, excludeDescendants: false, excludeDependents: true)
    expect(!depCandidatesForOther.contains(where: { $0.rowID == rChild || $0.rowID == rOther }), "depends_on picker must exclude self and downstream dependent")
    expect(FocalTaskReferencePickerModel.formatCommaIDs(["u11111", " u22222 ", "u11111"]) == "u11111, u22222", "multi-select formatter must deduplicate and join with comma")

    // 3. Lazy source .md creation on explicit col_source_md click
    let idIndex = FocalIDPrefixIndex.build(vaultRootURL: root)
    let created = try FocalEntityPopoverBridge.ensureSourceMarkdown(
        existingRawPath: "",
        uid: "TSK20261226160000001-MAC1-001",
        title: "设计评审",
        status: "doing",
        vaultRootURL: root,
        idIndex: idIndex
    )
    expect(created.didCreate == true, "first lazy source creation must create file")
    expect(fm.fileExists(atPath: created.url.path), "lazy source .md file must exist on disk")
    expect(created.relativePath.hasPrefix("inbox/"), "lazy source .md must live under inbox/")
    let reopened = try FocalEntityPopoverBridge.ensureSourceMarkdown(
        existingRawPath: created.relativePath,
        uid: "TSK20261226160000001-MAC1-001",
        title: "设计评审",
        status: "doing",
        vaultRootURL: root,
        idIndex: idIndex
    )
    expect(reopened.didCreate == false && reopened.url == created.url, "second call must reuse existing .md")
    var threwMissing = false
    do {
        _ = try FocalEntityPopoverBridge.ensureSourceMarkdown(
            existingRawPath: "inbox/nonexistent.md",
            uid: "TSK-MISSING",
            title: "缺失",
            status: "todo",
            vaultRootURL: root,
            idIndex: idIndex
        )
    } catch FocalSourceLinkError.missingSourceFile {
        threwMissing = true
    }
    expect(threwMissing, "missing non-empty source path must NOT auto-create empty file")
    var threwEscape = false
    do {
        _ = try FocalEntityPopoverBridge.ensureSourceMarkdown(
            existingRawPath: "../outside.md",
            uid: "TSK-ESC",
            title: "越界",
            status: "todo",
            vaultRootURL: root,
            idIndex: idIndex
        )
    } catch FocalSourceLinkError.pathEscape {
        threwEscape = true
    }
    expect(threwEscape, "path escape must be rejected")

    // 4. VellumLite hidden YAML editing lossless save + undo-preserving hot refresh (with BOM)
    let suiteName = "com.focal.r3test.\(UUID().uuidString)"
    let testDefaults = UserDefaults(suiteName: suiteName)!
    defer { testDefaults.removePersistentDomain(forName: suiteName) }
    let prefs = SourceEditorPreferencesStore(defaults: testDefaults)
    prefs.hideTopYAMLBlock = true
    prefs.autoSaveOnEdit = false

    let yamlFile = root.appendingPathComponent("yaml-lossless.md")
    let bom: [UInt8] = [0xEF, 0xBB, 0xBF]
    let originalYAML = "---\ntask: Y\nschema_v: 3\nid: TSK-YAML-01\ntitle: \"无损测试\"\nstatus: doing\ncustom_raw: keep: exact  spacing\n---\n"
    let originalBody = "第一行正文\n"
    try Data(bom + Array((originalYAML + originalBody).utf8)).write(to: yamlFile)

    let drawer = FocalSourceDrawerSessionController(prefs: prefs)
    drawer.load(fileURL: yamlFile)
    expect(drawer.hasProtectedFrontmatter, "YAML frontmatter must be detected and protected")
    let visibleEnd = drawer.session.visibleUTF8Bytes.count
    var edited = drawer.session
    edited.replaceVisibleText(in: visibleEnd..<visibleEnd, with: "新增正文")
    drawer.handleSessionCommit(edited)
    expect(drawer.isDirty && drawer.session.undoCount > 0, "body edit must mark dirty and record undo")

    let updatedYAML = "---\ntask: Y\nschema_v: 3\nid: TSK-YAML-01\ntitle: \"无损测试\"\nstatus: done\nprogress: 100\ncustom_raw: keep: exact  spacing\n---\n"
    let refreshed = drawer.refreshFrontmatter(fromRawDiskBytes: bom + Array((updatedYAML + originalBody).utf8))
    expect(refreshed, "external YAML change must hot-refresh frontmatter")
    expect(drawer.session.undoCount > 0, "YAML hot refresh must preserve body Undo stack")

    try Data(bom + Array((updatedYAML + originalBody).utf8)).write(to: yamlFile)
    expect(drawer.saveBodyPreservingFrontmatter(), "saveBodyPreservingFrontmatter must succeed")
    let savedBytes = Array(try Data(contentsOf: yamlFile))
    expect(savedBytes.starts(with: bom), "UTF-8 BOM must be preserved")
    let savedText = String(decoding: savedBytes.dropFirst(3), as: UTF8.self)
    expect(savedText == updatedYAML + originalBody + "新增正文", "saved bytes must match exact refreshed YAML + edited body")

    // 5. Missing external tool graceful fallback to built-in VellumLite
    var fallbackOpenedURL: URL?
    let fallbackResult = ExternalEditorLauncher.launch(
        fileURL: yamlFile,
        mode: .externalTool,
        tool: .obsidian,
        prefs: prefs,
        appLocator: { _, _ in nil },
        onOpenInVellumLite: { fallbackOpenedURL = $0 }
    )
    expect(fallbackResult.isWarning == true, "missing external tool must return warning banner")
    expect(fallbackOpenedURL == yamlFile, "missing external tool must fallback to built-in VellumLite")
    expect(fallbackResult.message.contains("VellumLite"), "fallback message must mention VellumLite")

    // 6. PathBookmarkSidecarStore regression outside .mtable + CustomOpenHandlers assembly
    let bookmarkDB = sidecarPolicy.bookmarkDatabaseURL()
    let bookmarkStore = PathBookmarkSidecarStore(databaseURL: bookmarkDB, locationPolicy: sidecarPolicy)
    let bridge = FocalEntityPopoverBridge(bookmarkStore: bookmarkStore, prefs: prefs, drawerController: drawer)
    let storedCount = bridge.storeBookmarks(for: [yamlFile, root])
    expect(storedCount == 2, "expected 2 stored bookmarks, got \(storedCount)")
    expect(!bookmarkDB.path.contains(FocalMTableIdentifiers.packageDirectoryName), "bookmark DB must remain outside .mtable")
    expect(bookmarkStore.lookupBookmark(for: yamlFile.path) != nil, "direct file bookmark lookup must succeed")
    expect(bookmarkStore.lookupBookmark(for: created.url.path) != nil, "parent directory prefix bookmark lookup must succeed")

    var handlerOpened: URL?
    let handlers = bridge.makeCustomOpenHandlers(
        vaultRootURL: root,
        recordID: "TSK-YAML-01",
        appLocator: { _, _ in nil },
        onOpenInVellumLite: { handlerOpened = $0 }
    )
    let sampleVal = MTableFilePathValue(path: yamlFile.path, kind: .file, note: "测试说明")
    let hostRes = handlers.openInHost?(yamlFile, sampleVal)
    expect(hostRes != nil && hostRes?.isWarning == false && handlerOpened == yamlFile, "openInHost handler must open in VellumLite")
    let toolRes = handlers.openWithTool?(yamlFile, sampleVal)
    expect(toolRes?.isWarning == true, "openWithTool with missing app must degrade cleanly")

    // 7. Native field editor popovers (date, dateTime, singleSelect, multiSelect, phone, email, geoLocation)
    let palette = SurfacePalette.preset(.baici)
    let datePopover = WorkspaceDatePickerPopover(initialRaw: "2026-12-28", includeTime: false, palette: palette, onCommit: { _ in })
    datePopover.loadView()
    expect(datePopover.currentInputValue.contains("2026-12-28"), "date popover must parse initial YYYY-MM-DD value")

    let dateTimePopover = WorkspaceDatePickerPopover(initialRaw: "2026-12-28 14:30", includeTime: true, palette: palette, onCommit: { _ in })
    dateTimePopover.loadView()
    expect(dateTimePopover.currentInputValue.contains("2026-12-28") && dateTimePopover.currentInputValue.contains("14:30"), "dateTime popover must preserve date and time")

    let schemaCols = Dictionary(uniqueKeysWithValues: FocalMTableSchemaBootstrap.tasksSchema.columns.map { ($0.id, $0) })
    let kindCol = schemaCols[FocalMTableColumns.kind]!
    let singleSelectPopover = WorkspaceSelectOptionsPopover(isMultiSelect: false, options: kindCol.options, selected: ["task+clip"], palette: palette, onCommitSelection: { _ in })
    singleSelectPopover.loadView()
    expect(singleSelectPopover.currentSelection == ["task+clip"], "singleSelect popover must keep task+clip selection")

    let parsedTags = WorkspaceSelectOptionsPopover.parseSelection(raw: "alpha, beta, alpha")
    expect(parsedTags == ["alpha", "beta"], "multiSelect parseSelection must trim and deduplicate comma-separated tags")
    expect(WorkspaceSelectOptionsPopover.formatSelection(parsedTags, isMultiSelect: true) == "alpha, beta", "multiSelect formatSelection must emit comma-separated string")
    let multiSelectPopover = WorkspaceSelectOptionsPopover(isMultiSelect: true, options: parsedTags.map { SelectOption(id: $0, label: $0, color: .slate) }, selected: parsedTags, palette: palette, onCreateOption: { _, _ in }, onCommitSelection: { _ in })
    multiSelectPopover.loadView()
    expect(multiSelectPopover.currentSelection == ["alpha", "beta"], "multiSelect popover must reflect initial selections")

    let phonePopover = WorkspacePhoneActionPopover(initialRaw: "13800138000", startInEditMode: false, onCommit: { _ in })
    phonePopover.loadView()
    let emailPopover = WorkspaceEmailActionPopover(initialRaw: "dev@example.com", startInEditMode: false, onCommit: { _ in })
    emailPopover.loadView()
    let geoPopover = WorkspaceGeoLocationPopover(initialRaw: "上海", onCommit: { _ in })
    geoPopover.loadView()

    // 8. Column width defaults (P1 columns), 56pt floor, per-mode persistence, reset, and resize hit-test
    expect(FocalMacComplexityMode.defaultWidth(for: FocalMTableColumns.taskType) == 92, "col_task_type default width must be explicit")
    expect(FocalMacComplexityMode.defaultWidth(for: FocalMTableColumns.members) == 156, "col_members default width must be explicit")
    expect(FocalMacComplexityMode.defaultWidth(for: FocalMTableColumns.tags) == 152, "col_tags default width must be explicit")
    expect(FocalMacComplexityMode.defaultWidth(for: FocalMTableColumns.dependsOn) == 164, "col_depends_on default width must be explicit")
    expect(FocalMacComplexityMode.defaultWidth(for: FocalMTableColumns.summary) == 240, "col_summary default width must be explicit")
    expect(FocalMacComplexityMode.defaultWidth(for: FocalMTableColumns.blockedReason) == 180, "col_blocked_reason default width must be explicit")
    expect(FocalMacComplexityMode.defaultWidth(for: FocalMTableColumns.actualStart) == 148, "col_actual_start default width must be explicit")
    expect(FocalMacComplexityMode.defaultWidth(for: FocalMTableColumns.remMin) == 88, "col_rem_min default width must be explicit")
    expect(FocalMacComplexityMode.clampColumnWidth(12) == 56, "column width clamp must enforce 56pt floor")
    expect(FocalMacComplexityMode.clampColumnWidth(1200) == 800, "column width clamp must enforce 800pt ceiling")

    let widthSuiteName = "com.focal.app.r3test.widths.\(UUID().uuidString)"
    let widthDefaults = UserDefaults(suiteName: widthSuiteName)!
    defer { widthDefaults.removePersistentDomain(forName: widthSuiteName) }

    FocalMacComplexityMode.saveCustomColumnWidths([FocalMTableColumns.title: 360, FocalMTableColumns.status: 20], for: .lightList, defaults: widthDefaults)
    FocalMacComplexityMode.saveCustomColumnWidths([FocalMTableColumns.title: 420], for: .projectEng, defaults: widthDefaults)
    let loadedLight = FocalMacComplexityMode.loadCustomColumnWidths(for: .lightList, defaults: widthDefaults)
    let loadedEng = FocalMacComplexityMode.loadCustomColumnWidths(for: .projectEng, defaults: widthDefaults)
    expect(loadedLight[FocalMTableColumns.title] == 360, "lightList custom title width must persist")
    expect(loadedLight[FocalMTableColumns.status] == 56, "persisted column width below 56pt must clamp to 56pt")
    expect(loadedEng[FocalMTableColumns.title] == 420, "projectEng custom title width must stay isolated from lightList")
    var resetLight = loadedLight
    resetLight.removeValue(forKey: FocalMTableColumns.title)
    FocalMacComplexityMode.saveCustomColumnWidths(resetLight, for: .lightList, defaults: widthDefaults)
    expect(FocalMacComplexityMode.resolvedWidth(for: FocalMTableColumns.title, customWidths: FocalMacComplexityMode.loadCustomColumnWidths(for: .lightList, defaults: widthDefaults)) == 280, "resetting column width must restore default")

    let resizedColSizes = lightProj.snapshot.schema.columns.map {
        FocalMacComplexityMode.resolvedWidth(for: $0.id, customWidths: loadedLight)
    }
    let resizeGeometry = GridGeometryIndex(
        rows: PrefixSumAxis(sizes: [32.0, 34.0, 34.0]),
        columns: PrefixSumAxis(sizes: resizedColSizes),
        frozenRowCount: 1,
        frozenColumnCount: 2,
        backingScale: 2.0
    )
    let hitCol0 = resizeGeometry.hitTestColumnResizeBoundary(viewportX: 56.0, viewportY: 16.0, scrollX: 0)
    expect(hitCol0 == 0, "hitTestColumnResizeBoundary must hit trailing edge of resized col 0 (56pt)")
    let hitCol1 = resizeGeometry.hitTestColumnResizeBoundary(viewportX: 56.0 + 360.0, viewportY: 16.0, scrollX: 0)
    expect(hitCol1 == 1, "hitTestColumnResizeBoundary must hit trailing edge of resized col 1 (416pt)")
    let hitBodyMiss = resizeGeometry.hitTestColumnResizeBoundary(viewportX: 56.0, viewportY: 60.0, scrollX: 0)
    expect(hitBodyMiss == nil, "hitTestColumnResizeBoundary must ignore body rows below header")

    // 9. Inspector visibility state machine regression (decoupled from selectedRowID)
    let session = FocalMacMTableSessionController()
    expect(session.isInspectorPresented == false, "inspector must start collapsed")
    session.toggleInspector()
    expect(session.isInspectorPresented == false && session.selectedRowID == nil, "opening inspector with empty table must remain closed")
    FocalMacVaultCaptureBridge.shared.testCoordinator = coord
    await session.attach(vaultRootPath: root.path)
    expect(session.rowCount == 4, "session must load 4 rows (2 lightweight + 2 markdown) via attach (got \(session.rowCount), err=\(session.errorMessage ?? "nil"))")
    expect(session.isInspectorPresented == false, "attaching vault must not auto-open inspector")
    session.toggleInspector()
    expect(session.isInspectorPresented == true && session.selectedRowID == session.renderedSnapshot.rowID(at: 0), "first inspector open must auto-focus row 0")
    let preservedRowID = session.selectedRowID
    session.toggleInspector()
    expect(session.isInspectorPresented == false && session.selectedRowID == preservedRowID, "closing inspector must preserve selectedRowID")
    session.selectedRowID = childRowID
    session.toggleInspector()
    expect(session.isInspectorPresented == true && session.selectedRowID == childRowID, "re-opening inspector must preserve valid selection")

    // 10. FocalToolbarConfiguration categories, 2A default, self-healing migration & presets
    runToolbarConfigurationAssertions()

    // 10b. Exclusive sidebar filter matcher invariants (all-tasks, global badges, project-only inbox)
    runSidebarNavigationAssertions()

    // P3: Multi-select row selection helpers, batch status/field updates, impact preview, and safe delete
    let selA = try await coord.insertLightweightTodo(title: "批量任务 A")
    let selB = try await coord.insertLightweightTodo(title: "批量任务 B", extraCells: [FocalMTableColumns.parentID: selA.rawValue])
    let selC = try await coord.insertLightweightTodo(title: "批量任务 C")
    let p3MDName = "focal-r3-p3-\(UUID().uuidString.prefix(8)).md"
    let p3MDURL = root.appendingPathComponent("inbox/\(p3MDName)")
    try fm.createDirectory(at: p3MDURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    try """
    ---
    task: Y
    id: r3p3md
    title: 带文件批量任务
    status: todo
    ---
    内容
    """.write(to: p3MDURL, atomically: true, encoding: .utf8)
    _ = try await coord.ingestMarkdown(at: p3MDURL)
    let batchSession = FocalMacMTableSessionController()
    batchSession.syncCoordinator = coord
    batchSession.activeVaultRootURL = root
    await batchSession.reloadFromStore(coord)
    batchSession.selectSingleRow(selA)
    expect(batchSession.selectedRowIDs == [selA], "single row selection must sync selectedRowIDs")
    batchSession.toggleRowInSelection(selC)
    expect(batchSession.selectedRowIDs == [selA, selC], "cmd-click toggle must add discrete row")
    batchSession.toggleRowInSelection(selA)
    expect(batchSession.selectedRowIDs == [selC], "cmd-click toggle must remove existing row")
    batchSession.selectAllVisibleRows()
    expect(batchSession.selectedRowIDs.count == batchSession.renderedSnapshot.rowCount, "cmd-A must select all visible rows")
    batchSession.clearSelection()
    expect(batchSession.selectedRowIDs.isEmpty && batchSession.selectedRowID == nil, "Esc must clear selection")
    let visIDs = batchSession.visibleRowIDsInOrder()
    if visIDs.count >= 3 {
        batchSession.selectSingleRow(visIDs[0])
        batchSession.selectRowRange(to: visIDs[2])
        expect(batchSession.selectedRowIDs == Set(visIDs[0...2]), "Shift-click range must select contiguous visible rows")
    }
    guard let p3MDRow = batchSession.baseRows.first(where: { ($0.rawCells[FocalMTableColumns.uid] ?? nil) == "r3p3md" })?.id else {
        fatalError("missing r3p3md row")
    }
    batchSession.selectRows([selA, p3MDRow], anchor: selA, focus: p3MDRow)
    await batchSession.batchSetStatus(to: "done")
    expect(batchSession.rawValue(rowID: selA, columnID: FocalMTableColumns.status) == "done", "batchSetStatus must mark row done")
    expect(batchSession.rawValue(rowID: p3MDRow, columnID: FocalMTableColumns.progress) == "100", "batchSetStatus done must set progress=100")
    await batchSession.batchUpdateField(columnID: FocalMTableColumns.priority, value: "p1")
    expect(batchSession.rawValue(rowID: selA, columnID: FocalMTableColumns.priority) == "p1", "batchUpdateField must update priority")
    let impact = batchSession.computeDeleteImpact(for: [selA, p3MDRow])
    expect(impact.rowCount == 2 && impact.promotedChildCount == 1 && impact.linkedMarkdownCount == 1, "delete impact must report 2 rows, 1 child, 1 .md")
    let keepReport = await batchSession.deleteRows([selA], promoteChildrenToRoot: true, trashLinkedMarkdown: false)
    expect(keepReport?.promotedChildRowIDs == [selB], "deleting parent must promote unselected child")
    expect(batchSession.rawValue(rowID: selB, columnID: FocalMTableColumns.parentID).isEmpty, "promoted child parent_id must be cleared")
    let trashReport = await batchSession.deleteRows([p3MDRow], promoteChildrenToRoot: true, trashLinkedMarkdown: true)
    expect(trashReport?.trashedMarkdownPaths.count == 1 && !fm.fileExists(atPath: p3MDURL.path), "trash delete must move .md to Trash")
    let trashedP3 = fm.homeDirectoryForCurrentUser.appendingPathComponent(".Trash/\(p3MDName)")
    if fm.fileExists(atPath: trashedP3.path) { try? fm.removeItem(at: trashedP3) }

    // 4. Dynamic multi-sheet catalog, store cache, sheet CRUD, and generic return stack (P1)
    let msSession = FocalMacMTableSessionController()
    msSession.syncCoordinator = coord
    msSession.activeVaultRootURL = root
    msSession.tableStores[FocalMTableIdentifiers.primaryTableID] = await coord.store
    await msSession.reloadFromStore(coord)
    await msSession.loadSheetCatalog(vaultRootURL: root, forceReopen: true)
    expect(msSession.sheets.count >= 2, "dynamic catalog must load primary + tbl_contacts")
    expect(msSession.tableStore(for: FocalMTableIdentifiers.contactsTableID) != nil, "contacts store must be cached in tableStores")
    guard let newSheet = await msSession.createSheet(title: "客户清单") else {
        fatalError("createSheet failed: \(msSession.errorMessage ?? "unknown")")
    }
    expect(msSession.activeTableID == newSheet.id, "createSheet must switch activeTableID to new sheet")
    expect(msSession.tableStore(for: newSheet.id) != nil, "new sheet store must be cached by tableID")
    let insertedCustom = await msSession.insertTableRow(
        tableID: newSheet.id,
        rawCells: [FocalSheetCatalogDefaults.primaryTitleColumnID: "Acme Corp"]
    )
    expect(insertedCustom != nil, "insertTableRow must succeed on custom sheet")
    expect(msSession.snapshot(for: newSheet.id)?.rowCount == 1, "custom sheet snapshot must reflect inserted row")
    let renamed = await msSession.renameSheet(tableID: newSheet.id, to: "重点客户")
    expect(renamed && msSession.tableTitle(for: newSheet.id) == "重点客户", "renameSheet must update catalog title")
    msSession.jumpToSheet(tableID: FocalMTableIdentifiers.contactsTableID, rowID: nil, fromColumnID: FocalSheetCatalogDefaults.primaryTitleColumnID)
    expect(msSession.currentReturnTarget?.tableID == newSheet.id && msSession.currentReturnTarget?.rowTitle == "Acme Corp", "generic return stack must record custom source sheet/row")
    msSession.returnToPreviousSheet()
    expect(msSession.activeTableID == newSheet.id && msSession.returnStack.isEmpty, "returnToPreviousSheet must restore custom sheet")
    let deletedPrimary = await msSession.deleteSheet(tableID: FocalMTableIdentifiers.primaryTableID)
    expect(!deletedPrimary, "deleteSheet must refuse primary table")
    let deletedCustom = await msSession.deleteSheet(tableID: newSheet.id)
    expect(deletedCustom && msSession.tableStore(for: newSheet.id) == nil, "deleteSheet must remove custom sheet and evict store cache")
    expect(msSession.activeTableID != newSheet.id, "deleting active sheet must fall back to a valid sheet")

    // 13. P3 graph index sidecar & generic cross-table reference binding
    let graphService = FocalMacGraphIndexService(locationPolicy: sidecarPolicy)
    let pkgURL = FocalMTableSchemaBootstrap.packageURL(in: root)
    let graphDBURL = FocalMacGraphIndexService.cacheDatabaseURL(for: pkgURL, locationPolicy: sidecarPolicy)
    expect(!graphDBURL.path.hasPrefix(pkgURL.path), "graph index sidecar must live outside .mtable")
    expect(graphDBURL.path.hasPrefix(sidecarRoot.appendingPathComponent("Caches").standardizedFileURL.path), "graph index sidecar must live in Caches root")
    let refColID = ColumnID("col_customer")
    let linkSchema = TableSchema(columns: [
        ColumnDefinition(id: FocalSheetCatalogDefaults.primaryTitleColumnID, name: "标题", typeID: .text, isPrimary: true),
        ColumnDefinition(id: refColID, name: "关联客户", typeID: .reference)
    ])
    guard let custSheet = await msSession.createSheet(title: "客户库"),
          let dealSheet = await msSession.createSheet(title: "商机表", schema: linkSchema) else {
        fatalError("createSheet for P3 graph test failed")
    }
    guard let custRowID = await msSession.insertTableRow(tableID: custSheet.id, rawCells: [FocalSheetCatalogDefaults.primaryTitleColumnID: "星河科技"]) else {
        fatalError("insertTableRow custRowID failed")
    }
    let configured = await msSession.configureReferenceColumn(tableID: dealSheet.id, columnID: refColID, targetTableID: custSheet.id, titleColumnID: FocalSheetCatalogDefaults.primaryTitleColumnID)
    expect(configured, "configureReferenceColumn must persist reference target")
    let targetRef = ReferenceTarget(providerID: "mtable.package", workspaceID: pkgURL.lastPathComponent, objectType: "table:\(custSheet.id)", objectID: custRowID.rawValue, fallbackTitle: "星河科技")
    let encodedRef = String(data: try JSONEncoder().encode(targetRef), encoding: .utf8)
    guard let dealRowID = await msSession.insertTableRow(tableID: dealSheet.id, rawCells: [FocalSheetCatalogDefaults.primaryTitleColumnID: "年度续费", refColID: encodedRef]) else {
        fatalError("insertTableRow dealRowID failed")
    }
    expect(graphService.openAndSync(packageURL: pkgURL) != nil, "graph index openAndSync must succeed")
    expect(graphService.resolveTitle(tableID: custSheet.id, rowID: custRowID) == "星河科技", "graph index must resolve target row title")
    expect(graphService.resolveTitle(for: targetRef) == "星河科技", "graph index must resolve ReferenceTarget title")
    expect(graphService.incomingReferenceCount(toTableID: custSheet.id, rowID: custRowID) == 1, "referenced customer must have incomingReferenceCount == 1")
    expect(graphService.isRowReferenced(tableID: custSheet.id, rowID: custRowID), "isRowReferenced must be true before clear")
    expect(graphService.backlinks(toTableID: custSheet.id, rowID: custRowID).first?.sourceRowID == dealRowID, "backlinks must record deal sourceRowID")
    let targets = try graphService.availableReferenceTargets(in: custSheet.id, titleColumnID: FocalSheetCatalogDefaults.primaryTitleColumnID)
    expect(targets.contains(where: { $0.objectID == custRowID.rawValue && $0.fallbackTitle == "星河科技" }), "availableReferenceTargets must include indexed target row")
    _ = await msSession.setTableCellValue(tableID: dealSheet.id, rowID: dealRowID, columnID: refColID, value: nil)
    expect(graphService.syncSingleTable(tableID: dealSheet.id, packageURL: pkgURL), "syncSingleTable must re-index updated deal table")
    expect(graphService.incomingReferenceCount(toTableID: custSheet.id, rowID: custRowID) == 0 && !graphService.isRowReferenced(tableID: custSheet.id, rowID: custRowID), "clearing reference must drop incomingReferenceCount to 0")
    graphService.reset()

    // 10. P4 ViewStore builtin presets, persistence & workbench projection (search/filter/sort/group)
    let wbCtrl = FocalMacWorkbenchStateController()
    let tasksSchema = FocalMTableSchemaBootstrap.tasksSchema
    wbCtrl.attach(packageURL: pkgURL, initialTasksMode: .lightList, tasksSchema: tasksSchema)
    let presetIDs = Set(wbCtrl.viewSpaceItems(for: FocalMTableIdentifiers.primaryTableID).map(\.id))
    expect(presetIDs.contains(FocalMTableIdentifiers.lightListViewID), "builtin presets must include lightListViewID")
    expect(presetIDs.contains(FocalMTableIdentifiers.projectEngineeringViewID), "builtin presets must include projectEngineeringViewID")
    expect(wbCtrl.selectView(tableID: FocalMTableIdentifiers.primaryTableID, viewID: FocalMTableIdentifiers.projectEngineeringViewID, schema: tasksSchema) == .projectEng, "selectView must map projectEngineeringViewID to .projectEng")
    let baseDocURL = pkgURL.appendingPathComponent(FocalMacWorkbenchStateController.baseViewsRelativePath)
    let savedDoc = try JSONDecoder().decode(PackageViewDocument.self, from: Data(contentsOf: baseDocURL))
    expect(savedDoc.views.contains(where: { $0.id == FocalMTableIdentifiers.lightListViewID }) && savedDoc.views.contains(where: { $0.id == FocalMTableIdentifiers.projectEngineeringViewID }), "PackageViewDocument must persist both builtin preset views")
    let customView = try wbCtrl.saveCustomView(tableID: FocalMTableIdentifiers.primaryTableID, name: "阻塞聚焦", datasetID: FocalMTableIdentifiers.tasksDatasetID, schema: tasksSchema)
    let wbReload = FocalMacWorkbenchStateController()
    wbReload.attach(packageURL: pkgURL, initialTasksMode: .lightList, tasksSchema: tasksSchema)
    expect(wbReload.viewSpaceItems(for: FocalMTableIdentifiers.primaryTableID).contains(where: { $0.id == customView.id }), "custom view must round-trip via views/viewspace.json")
    var blockedBuiltinDelete = false
    do { try wbReload.deleteCustomView(tableID: FocalMTableIdentifiers.primaryTableID, viewID: FocalMTableIdentifiers.lightListViewID) } catch ViewSpaceMutationError.builtinReadOnly { blockedBuiltinDelete = true }
    expect(blockedBuiltinDelete, "deleting builtin preset view must throw builtinReadOnly")
    try wbReload.deleteCustomView(tableID: FocalMTableIdentifiers.primaryTableID, viewID: customView.id)

    var searchWB = TableWorkbenchState(); searchWB.searchQuery = "孙节点"
    let searchProj = FocalMacMTableProjectionBuilder.build(rows: dagRows, mode: .projectEng, collapsedRowIDs: [], revision: 10, workbenchState: searchWB)
    expect(searchProj.matchedRowCount == 1 && searchProj.snapshot.rowCount == 3, "search projection must retain ancestor chain for matched child")
    var filterWB = TableWorkbenchState(); filterWB.filterRules = [TableFilterRule(columnID: FocalMTableColumns.status, op: .equals, value: "done")]
    let filterProj = FocalMacMTableProjectionBuilder.build(rows: dagRows, mode: .projectEng, collapsedRowIDs: [], revision: 11, workbenchState: filterWB)
    expect(filterProj.matchedRowCount == 1 && filterProj.snapshot.rowID(at: 0) == rOther, "filter projection must match done row")
    var sortWB = TableWorkbenchState(); sortWB.multiSorts = [SortKey(columnID: FocalMTableColumns.code, direction: .descending)]
    let sortProj = FocalMacMTableProjectionBuilder.build(rows: dagRows, mode: .projectEng, collapsedRowIDs: [], revision: 12, workbenchState: sortWB)
    expect(sortProj.snapshot.rowID(at: 0) == rOther && sortProj.sortSummary.contains("↓"), "multi-sort descending must order roots and keep sortSummary")
    var groupWB = TableWorkbenchState(); groupWB.groupByColumnID = FocalMTableColumns.status
    let groupProj = FocalMacMTableProjectionBuilder.build(rows: dagRows, mode: .projectEng, collapsedRowIDs: [], revision: 13, workbenchState: groupWB)
    expect(!groupProj.groupHeadersByRowIndex.isEmpty && groupProj.groupCounts.count == 4 && !groupProj.hierarchyContext.isTreeMode, "groupBy projection must produce group headers/counts and disable tree connector lines")

    // 14. P6 multi-view canvas host, view switching, kanban drag / calendar move writeback & inspector open
    let mvModes: [WorkspaceActiveViewMode] = [.grid, .board, .gallery, .calendar, .chart]
    let mvCanvas = WorkspaceMultiViewCanvas(frame: NSRect(x: 0, y: 0, width: 960, height: 640))
    for mvMode in mvModes {
        msSession.mutateActiveWorkbenchState { $0.viewMode = mvMode }
        expect(msSession.activeWorkbenchState().viewMode == mvMode, "viewMode must switch to \(mvMode.rawValue)")
        if mvMode != .grid {
            mvCanvas.update(
                snapshot: groupProj.snapshot,
                mode: mvMode,
                groupByColumnID: FocalMTableColumns.status,
                frozenHeader: false,
                palette: .preset(.baici),
                isLocked: false
            )
        }
    }
    msSession.mutateActiveWorkbenchState { $0.viewMode = .grid }
    expect(FocalMacMultiViewActionBridge.resolveKanbanTargetValue(laneKey: "__EMPTY__", lanes: []) == nil, "empty lane sentinel must map to nil")
    expect(FocalMacMultiViewActionBridge.resolveKanbanTargetValue(laneKey: "doing", lanes: []) == "doing", "kanban lane raw value must pass through")
    let sampleLane = KanbanLane(key: "lane_done", rawValue: "done", label: "已完成", cards: [], isEmptyLane: false, acceptsDrop: true, readOnlyReason: nil, forbiddenReason: nil)
    expect(FocalMacMultiViewActionBridge.resolveKanbanTargetValue(laneKey: "lane_done", lanes: [sampleLane]) == "done", "kanban lane lookup must prefer projection rawValue")
    expect(FocalMacMultiViewActionBridge.shiftedDateString(raw: "2026-12-28", deltaDays: 5) == "2027-01-02", "calendar date shift must handle year rollover")
    expect(FocalMacMultiViewActionBridge.shiftedDateString(raw: "2026-12-28T09:30:00Z", deltaDays: -2) == "2026-12-26T09:30:00Z", "calendar date shift must preserve ISO time suffix")
    let statusColID = ColumnID("col_stage")
    let dateColID = ColumnID("col_start")
    let mvSchema = TableSchema(columns: [
        ColumnDefinition(id: FocalSheetCatalogDefaults.primaryTitleColumnID, name: "标题", typeID: .text, isPrimary: true),
        ColumnDefinition(id: statusColID, name: "阶段", typeID: .singleSelect, options: [SelectOption(id: "todo", label: "todo"), SelectOption(id: "doing", label: "doing")]),
        ColumnDefinition(id: dateColID, name: "日期", typeID: .date)
    ])
    guard let mvSheet = await msSession.createSheet(title: "多视图测试", schema: mvSchema) else {
        fatalError("createSheet for P6 multiview test failed")
    }
    let addedCol = await msSession.addColumn(tableID: mvSheet.id, name: "备注", typeID: .text)
    expect(addedCol && msSession.currentTableSchema(for: mvSheet.id).columns.count == 4, "SchemaOps addColumn must persist new column")
    let mvNewCells = FocalMacMultiViewActionBridge.makeNewRowCells(tableID: mvSheet.id, schema: mvSchema, title: "看板卡片", extraCells: [statusColID: "todo", dateColID: "2026-12-28"])
    guard let mvRowID = await msSession.insertTableRow(tableID: mvSheet.id, rawCells: mvNewCells) else {
        fatalError("insertTableRow for P6 multiview test failed")
    }
    let kanbanMoved = await msSession.setTableCellValue(tableID: mvSheet.id, rowID: mvRowID, columnID: statusColID, value: "doing")
    expect(kanbanMoved, "kanban drag writeback must succeed")
    expect(msSession.rawValue(tableID: mvSheet.id, rowID: mvRowID, columnID: statusColID) == "doing", "kanban drag writeback must update row value")
    let movedDate = FocalMacMultiViewActionBridge.shiftedDateString(raw: msSession.rawValue(tableID: mvSheet.id, rowID: mvRowID, columnID: dateColID), deltaDays: 3)
    expect(movedDate == "2026-12-31", "calendar shift must produce 2026-12-31")
    let calendarMoved = await msSession.setTableCellValue(tableID: mvSheet.id, rowID: mvRowID, columnID: dateColID, value: movedDate)
    expect(calendarMoved, "calendar move writeback must succeed")
    FocalMacMultiViewActionBridge.openRecord(rowID: mvRowID, tableID: mvSheet.id, controller: msSession)
    expect(msSession.isInspectorPresented && msSession.selectedRowID == mvRowID, "card click must open record inspector for clicked row")
    msSession.isInspectorPresented = false
    if let mvSnap = msSession.snapshot(for: mvSheet.id) {
        mvCanvas.update(snapshot: mvSnap, mode: .board, groupByColumnID: statusColID, frozenHeader: false, palette: .preset(.yemo), isLocked: false)
        mvCanvas.update(snapshot: mvSnap, mode: .calendar, groupByColumnID: statusColID, frozenHeader: false, palette: .preset(.baici), isLocked: false)
    }

    // 15. Table width modes, dynamic fitWindow resize, paper centering, threeLine style & sheet switch isolation
    expect(FocalMacWorkbenchStateController.defaultWorkbenchState().widthMode == .fitWindow, "default workbench state widthMode must be .fitWindow")
    let hostCoord = FocalMacTableHostView.Coordinator(controller: msSession)
    let hostContainer = FocalMacTableHostView.HostContainerView(surfaceView: hostCoord.surfaceView)
    hostCoord.attach(to: hostContainer)
    let fitProj = FocalMacMTableProjectionBuilder.build(rows: dagRows, mode: .lightList, collapsedRowIDs: [], revision: 20)
    expect(fitProj.snapshot.schema.columns.count == 6, "lightList projection must expose 6 columns")
    hostContainer.frame = NSRect(x: 0, y: 0, width: 1397, height: 600)
    hostContainer.layoutSubtreeIfNeeded()
    hostCoord.apply(
        snapshot: fitProj.snapshot, hierarchyContext: fitProj.hierarchyContext,
        mode: .lightList, colorScheme: .light, revision: 101,
        baselineOverlay: nil, overlayRevision: 0, sheetTab: .tasks,
        widthMode: .fitWindow, tableStyle: .grid, activeTableID: FocalMTableIdentifiers.primaryTableID
    )
    expect(abs(hostCoord.geometry.contentWidth - 1397) <= 1.0, ".fitWindow at 1397pt must fill viewport width, got \(hostCoord.geometry.contentWidth)")
    hostContainer.frame = NSRect(x: 0, y: 0, width: 900, height: 600)
    hostContainer.layoutSubtreeIfNeeded()
    expect(abs(hostCoord.geometry.contentWidth - 900) <= 1.0, ".fitWindow shrunk to 900pt must converge to 900pt, got \(hostCoord.geometry.contentWidth)")

    hostContainer.frame = NSRect(x: 0, y: 0, width: 1397, height: 600)
    hostCoord.apply(
        snapshot: fitProj.snapshot, hierarchyContext: fitProj.hierarchyContext,
        mode: .lightList, colorScheme: .light, revision: 102,
        baselineOverlay: nil, overlayRevision: 0, sheetTab: .tasks,
        widthMode: .a4Portrait, tableStyle: .threeLine, activeTableID: FocalMTableIdentifiers.primaryTableID
    )
    hostContainer.layoutSubtreeIfNeeded()
    expect(abs(hostCoord.surfaceView.frame.width - 760) <= 0.5, ".a4Portrait surfaceView width must be 760pt, got \(hostCoord.surfaceView.frame.width)")
    expect(abs(hostCoord.surfaceView.frame.minX - 318) <= 0.5, ".a4Portrait in 1397pt container must center at minX=318, got \(hostCoord.surfaceView.frame.minX)")
    expect(hostCoord.displayOptions.isThreeLineStyle == true, "tableStyle == .threeLine must propagate to GridDisplayOptions.isThreeLineStyle")

    hostCoord.apply(
        snapshot: fitProj.snapshot, hierarchyContext: fitProj.hierarchyContext,
        mode: .lightList, colorScheme: .light, revision: 103,
        baselineOverlay: nil, overlayRevision: 0, sheetTab: .tasks,
        widthMode: .freeWidth, tableStyle: .grid, activeTableID: FocalMTableIdentifiers.primaryTableID
    )
    expect(abs(hostCoord.geometry.contentWidth - 882) <= 0.5, ".freeWidth must keep static default total width 882pt, got \(hostCoord.geometry.contentWidth)")
    expect(hostCoord.displayOptions.isThreeLineStyle == false, "tableStyle == .grid must clear GridDisplayOptions.isThreeLineStyle")

    // Custom column widths must be preserved while remaining flexible columns absorb extra width, and isolated on table switch
    let fitCustom = FocalMacTableHostView.Coordinator.resolvedColumnWidths(
        columns: fitProj.snapshot.schema.columns,
        customWidths: [FocalMTableColumns.title: 400],
        fitTotalWidth: 1397
    )
    let titleIdx = fitProj.snapshot.schema.columns.firstIndex(where: { $0.id == FocalMTableColumns.title })!
    expect(abs(fitCustom[titleIdx] - 400) <= 0.5, ".fitWindow must keep customized column width")
    expect(abs(fitCustom.reduce(0, +) - 1397) <= 1.0, ".fitWindow with custom column width must still fill 1397pt")
    hostCoord.customColumnWidths[FocalMTableColumns.title] = 400
    hostCoord.scrollX = 40; hostCoord.scrollY = 20
    hostCoord.apply(
        snapshot: fitProj.snapshot, hierarchyContext: fitProj.hierarchyContext,
        mode: .lightList, colorScheme: .light, revision: 104,
        baselineOverlay: nil, overlayRevision: 0, sheetTab: .tasks,
        widthMode: .fitWindow, tableStyle: .grid, activeTableID: mvSheet.id
    )
    expect(hostCoord.scrollX == 0 && hostCoord.scrollY == 0 && hostCoord.selection == nil, "switching activeTableID must reset scroll and selection")
    expect(hostCoord.customColumnWidths.isEmpty, "switching to non-tasks sheet must isolate tasks customColumnWidths")

    // 16. Grouped synthetic row alignment, interaction guards, selectAll exclusion & readable storage error
    hostCoord.apply(
        snapshot: groupProj.snapshot, hierarchyContext: groupProj.hierarchyContext,
        mode: .projectEng, colorScheme: .light, revision: 105,
        baselineOverlay: nil, overlayRevision: 0, sheetTab: .tasks,
        widthMode: .fitWindow, tableStyle: .grid, activeTableID: FocalMTableIdentifiers.primaryTableID,
        groupHeaders: groupProj.groupHeadersByRowIndex
    )
    let rawGroupKeys = Set(groupProj.groupHeadersByRowIndex.keys)
    let shiftedKeys = Set(hostCoord.displayOptions.groupHeadersByRowIndex.keys)
    expect(shiftedKeys == Set(rawGroupKeys.map { $0 + 1 }), "displayOptions.groupHeadersByRowIndex must shift keys by +1 for usesSyntheticHeader")
    let syntheticIDs = Set(rawGroupKeys.compactMap { groupProj.snapshot.rowID(at: $0) })
    let realIDs = FocalMacGroupRowSupport.dataRowIDs(in: groupProj.snapshot, groupHeaders: groupProj.groupHeadersByRowIndex)
    expect(!syntheticIDs.isEmpty && !realIDs.isEmpty && Set(realIDs).isDisjoint(with: syntheticIDs), "dataRowIDs must exclude every synthetic group header/footer RowID")
    if let firstSynth = rawGroupKeys.sorted().first {
        expect(hostCoord.groupHeaderInfo(atDisplayRow: firstSynth + 1) != nil, "groupHeaderInfo must resolve synthetic display row")
        let nextReal = FocalMacGroupRowSupport.adjacentDataDisplayRow(from: firstSynth + 1, step: 1, snapshot: groupProj.snapshot, groupHeaders: groupProj.groupHeadersByRowIndex, usesSyntheticHeader: true)
        if let nr = nextReal { expect(hostCoord.groupHeaderInfo(atDisplayRow: nr) == nil, "adjacentDataDisplayRow must skip synthetic rows") }
    }
    msSession.mutateActiveWorkbenchState { $0.groupByColumnID = FocalMTableColumns.status }
    let groupedVisible = msSession.visibleRowIDsInOrder()
    let groupedSynth = Set(msSession.groupHeadersByRowIndex.keys.compactMap { msSession.renderedSnapshot.rowID(at: $0) })
    expect(Set(groupedVisible).isDisjoint(with: groupedSynth), "visibleRowIDsInOrder must exclude synthetic group rows")
    msSession.selectAllVisibleRows()
    expect(msSession.selectedRowIDs.isDisjoint(with: groupedSynth), "selectAllVisibleRows must exclude synthetic group rows")
    if let anySynth = groupedSynth.first {
        expect(msSession.computeDeleteImpact(for: [anySynth]).rowCount == 0, "synthetic RowID must have delete impact rowCount == 0")
    }
    if let anyReal = groupedVisible.first {
        expect(msSession.computeDeleteImpact(for: [anyReal]).rowCount == 1, "real RowID must have delete impact rowCount == 1")
    }
    let formattedErr = FocalMacGroupRowSupport.formatError(PackageStorageError(.invalidPackageLayout, "Row 'fake' not found in focal.mtable"))
    expect(!formattedErr.contains("MTableKernel.PackageStorageError") && formattedErr.contains("未找到"), "formatError must translate PackageStorageError row-not-found into readable Chinese")
    msSession.clearSelection()
    msSession.mutateActiveWorkbenchState { $0.groupByColumnID = nil }

    // 17. P1/P2/P3 regressions: today-focus no implicit group, builtin parent_id toggle, no add-record footers, batch subtasks
    try await runR3P3Assertions(coord: coord, session: msSession, groupProj: groupProj, sampleRows: dagRows)

    print("PASS: r3_mac_clt (zero_md=OK, presets=2, lazy_md=OK, yaml_lossless_bom=OK, fallback=OK, bookmarks=2, popovers=OK, col_resize=OK, inspector_fsm=OK, toolbar_cfg=OK, batch_ops=OK, multisheet_p1=OK, graph_p3=OK, viewstore_p4=OK, multiview_p6=OK, width_adapt_p7=OK, group_rows_p8=OK, p3_batch_subtask=OK)")
}

await MainActor.run {
    // bootstrap AppKit main runloop safety
    _ = NSApplication.shared
}
try await runAll()
SWIFT

SDK_PATH="$(xcrun --show-sdk-path)"
ARCH="$(uname -m)"
TARGET="${ARCH}-apple-macosx15.0"

cat > "${WORK_DIR}/SessionTestShims.swift" <<'SWIFT'
import FocalCore
import FocalDesign
import FocalVaultBridge
import Foundation
import MTableKernel

enum FocalDonutDefaults {
    static let themePresetUserDefaultsKey = "com.focal.app.theme.preset.v1"
}

@MainActor
final class FocalMacVaultCaptureBridge {
    static let shared = FocalMacVaultCaptureBridge()
    var testCoordinator: VaultSyncCoordinator?
    func bind(controller: FocalMacMTableSessionController) {}
    func unbind(controller: FocalMacMTableSessionController) {}
    func coordinator(for url: URL) async throws -> VaultSyncCoordinator {
        guard let testCoordinator else { fatalError("Missing testCoordinator in CLT harness") }
        return testCoordinator
    }
    func reopenCoordinator(for url: URL) async throws -> VaultSyncCoordinator {
        guard let testCoordinator else { fatalError("Missing testCoordinator in CLT harness") }
        return testCoordinator
    }
}
SWIFT

swiftc -swift-version 6 -strict-concurrency=complete -sdk "$SDK_PATH" -target "$TARGET" \
  -I "$MODULES_OUT" \
  -L "$BUILD_ROOT" \
  -lFocalVaultBridge -lFocalDesign -lFocalCore \
  -lMTableMacWorkbench -lMTableWorkbench -lMTableSurface -lMTableLayout -lMTableKernel \
  -lVellumLite -lVellumDesign -lVellumKernel \
  -framework AppKit -framework SwiftUI -framework CryptoKit -framework Foundation -lsqlite3 \
  "${REPO_ROOT}/modules/apps/mac/mtable-workspace/FocalMacMTableModels.swift" \
  "${REPO_ROOT}/modules/apps/mac/mtable-workspace/FocalMacSheetCatalogModels.swift" \
  "${REPO_ROOT}/modules/apps/mac/mtable-workspace/FocalMacMTableProjectionBuilder.swift" \
  "${REPO_ROOT}/modules/apps/mac/mtable-workspace/FocalMacMTableProjectionBuilder+Workbench.swift" \
  "${REPO_ROOT}/modules/apps/mac/mtable-workspace/FocalMacWorkbenchStateController.swift" \
  "${REPO_ROOT}/modules/apps/mac/mtable-workspace/FocalTaskReferencePickerModel.swift" \
  "${REPO_ROOT}/modules/apps/mac/mtable-workspace/FocalMacMTableSessionController.swift" \
  "${REPO_ROOT}/modules/apps/mac/mtable-workspace/FocalMacMTableSessionController+Sync.swift" \
  "${REPO_ROOT}/modules/apps/mac/mtable-workspace/FocalMacMTableSessionController+Batch.swift" \
  "${REPO_ROOT}/modules/apps/mac/mtable-workspace/FocalMacMTableSessionController+Sheets.swift" \
  "${REPO_ROOT}/modules/apps/mac/mtable-workspace/FocalMacMTableSessionController+SheetOps.swift" \
  "${REPO_ROOT}/modules/apps/mac/mtable-workspace/FocalMacMTableSessionController+Contacts.swift" \
  "${REPO_ROOT}/modules/apps/mac/mtable-workspace/FocalMacMTableSessionController+SchemaOps.swift" \
  "${REPO_ROOT}/modules/apps/mac/mtable-workspace/FocalMacMTableSessionController+ColumnOrder.swift" \
  "${REPO_ROOT}/modules/apps/mac/mtable-workspace/FocalMacMTableSessionController+Workbench.swift" \
  "${REPO_ROOT}/modules/apps/mac/mtable-workspace/FocalMacMTableSessionController+SidebarContext.swift" \
  "${REPO_ROOT}/modules/apps/mac/mtable-workspace/FocalMacMultiViewHost+Support.swift" \
  "${REPO_ROOT}/modules/apps/mac/mtable-workspace/FocalMacMultiViewHost.swift" \
  "${REPO_ROOT}/modules/apps/mac/mtable-workspace/FocalMacPeoplePickerPopover.swift" \
  "${REPO_ROOT}/modules/apps/mac/mtable-workspace/FocalTaskReferencePickerPopover.swift" \
  "${REPO_ROOT}/modules/apps/mac/mtable-workspace/FocalMacGroupRowSupport.swift" \
  "${REPO_ROOT}/modules/apps/mac/mtable-workspace/FocalMacSubtaskBatchSupport.swift" \
  "${REPO_ROOT}/modules/apps/mac/mtable-workspace/FocalMacTableHostView.swift" \
  "${REPO_ROOT}/modules/apps/mac/mtable-workspace/FocalMacTableHostView+WidthLayout.swift" \
  "${REPO_ROOT}/modules/apps/mac/mtable-workspace/FocalMacTableHostView+Geometry.swift" \
  "${REPO_ROOT}/modules/apps/mac/mtable-workspace/FocalMacTableHostView+Interaction.swift" \
  "${REPO_ROOT}/modules/apps/mac/mtable-workspace/FocalMacTableHostView+MultiSelect.swift" \
  "${REPO_ROOT}/modules/apps/mac/mtable-workspace/FocalMacTableHostView+ColumnConfig.swift" \
  "${REPO_ROOT}/modules/apps/mac/mtable-workspace/FocalMacTableHostView+ColumnReorder.swift" \
  "${REPO_ROOT}/modules/apps/mac/mtable-workspace/FocalMacTableHostView+ColumnResize.swift" \
  "${REPO_ROOT}/modules/apps/mac/mtable-workspace/FocalMacTableHostView+FieldPopovers.swift" \
  "${REPO_ROOT}/modules/apps/mac/mtable-workspace/FocalMacTableHostView+ReferencePicker.swift" \
  "${REPO_ROOT}/modules/apps/mac/mtable-workspace/FocalMacGraphIndexService.swift" \
  "${REPO_ROOT}/modules/apps/shared/record-form/FocalRecordFormPeoplePickerView.swift" \
  "${REPO_ROOT}/modules/apps/mac/mtable-workspace/FocalMacBatchFieldEditPopover.swift" \
  "${REPO_ROOT}/modules/apps/mac/mtable-workspace/FocalMacBatchActionBar.swift" \
  "${REPO_ROOT}/modules/apps/mac/settings/FocalToolbarItemCatalog.swift" \
  "${REPO_ROOT}/modules/apps/mac/settings/FocalToolbarConfiguration.swift" \
  "${REPO_ROOT}/modules/apps/mac/source-editor/ExternalEditorLauncher.swift" \
  "${REPO_ROOT}/modules/apps/mac/source-editor/FocalSourceDrawerView.swift" \
  "${REPO_ROOT}/modules/apps/mac/source-editor/FocalEntityPopoverBridge.swift" \
  "${WORK_DIR}/SessionTestShims.swift" \
  "${REPO_ROOT}/tools/verify/test_r3_mac_toolbar_assertions.swift" \
  "${REPO_ROOT}/tools/verify/test_r3_sidebar_nav_assertions.swift" \
  "${REPO_ROOT}/tools/verify/test_r3_p3_assertions.swift" \
  "${WORK_DIR}/main.swift" \
  -o "${WORK_DIR}/r3_mac_test"

"${WORK_DIR}/r3_mac_test"
