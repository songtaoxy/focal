#!/usr/bin/env bash
set -euo pipefail

# CLT regression harness for Focal P1 full L1/L2 task fields, YAML<->Row round-trip,
# and idempotent legacy focal.mtable column/view migration.
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
BUILD_ROOT="${REPO_ROOT}/ops/.generated/clt-build/debug"
MODULES_OUT="${BUILD_ROOT}/modules"

if [ ! -f "${MODULES_OUT}/FocalVaultBridge.swiftmodule" ] || [ ! -f "${MODULES_OUT}/MTableKernel.swiftmodule" ] || [ ! -f "${MODULES_OUT}/FocalCore.swiftmodule" ]; then
  echo "Error: missing built modules in ${MODULES_OUT}. Run bash ops/release/build_mac_app_clt.sh debug first." >&2
  exit 1
fi

WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT

cat > "${WORK_DIR}/main.swift" <<'SWIFT'
import Foundation
import FocalCore
import MTableKernel
import FocalVaultBridge

func expect(_ condition: @autoclosure () throws -> Bool, _ message: String) rethrows {
    if !(try condition()) {
        fputs("FAIL: \(message)\n", stderr)
        exit(1)
    }
}

func run() async throws {
    let fm = FileManager.default
    let schema = FocalMTableSchemaBootstrap.tasksSchema
    let schemaByID = Dictionary(uniqueKeysWithValues: schema.columns.map { ($0.id, $0) })

    // 1. Verify full 44-column L1+L2 schema contract & col_kind / col_task_type separation
    expect(schema.columns.count == 44, "expected 44 task columns, got \(schema.columns.count)")
    expect(FocalMTableColumns.projectEngineeringOrder.count == 44, "projectEngineeringOrder must list all 44 columns")
    expect(Set(FocalMTableColumns.projectEngineeringOrder) == Set(schema.columns.map(\.id)), "projectEngineeringOrder must match schema IDs")
    expect(Set(FocalMTableColumns.lightListOrder).isSubset(of: Set(FocalMTableColumns.projectEngineeringOrder)), "lightList must be subset of projectEng")

    let kindCol = schemaByID[FocalMTableColumns.kind]!
    expect(kindCol.options.map(\.id) == ["task", "clip", "task+clip"], "col_kind must keep record shape options")
    expect(kindCol.name != schemaByID[FocalMTableColumns.taskType]!.name, "col_kind and col_task_type must have distinct display names")

    let taskTypeCol = schemaByID[FocalMTableColumns.taskType]!
    expect(taskTypeCol.options.map(\.id) == ["epic", "milestone", "feature", "task", "bug", "research", "ops", "meeting", "doc"], "col_task_type options mismatch")
    expect(schemaByID[FocalMTableColumns.progressMode]!.options.map(\.id) == ["auto", "manual"], "progress_mode options mismatch")
    expect(schemaByID[FocalMTableColumns.risk]!.options.map(\.id) == ["low", "medium", "high"], "risk options mismatch")
    expect(schemaByID[FocalMTableColumns.source]!.options.map(\.id) == ["manual", "voice", "clip", "ai", "import"], "source options mismatch")

    // 2. Full L1+L2 YAML <-> Row <-> TSV round-trip + list & alias normalization + unknown key passthrough
    let fullYAML: [String: String] = [
        "task": "Y",
        "clip": "Y",
        "schema_v": "3",
        "id": "TSK20261228150000001-MAC1-001",
        "code": "FCL-108",
        "type": "feature",
        "subtype": "ui",
        "title": "验证全量 L1/L2 字段双向映射",
        "parent_id": "ab3k9m",
        "project_id": "PRJ20261228150000001-MAC1-000",
        "milestone": "v4.2-GA",
        "section": "核心体验",
        "status": "doing",
        "priority": "p1",
        "progress": "75",
        "progress_mode": "manual",
        "weight": "3",
        "owner": "alice",
        "members": "[bob, carol]",
        "reporter": "dave",
        "reviewer": "eve",
        "watchers": "[frank, grace]",
        "start": "2026-12-28",
        "due": "2027-01-05",
        "sched": "2026-12-29",
        "actual_start": "2026-12-28T09:15:00Z",
        "done": "2027-01-04T18:00:00Z",
        "remind": "2026-12-29T09:00",
        "rec": "every 1 week on mon",
        "est": "180",
        "act": "90",
        "rem": "90",
        "summary": "补齐全量 L1+L2 任务管理字段",
        "remark": "阶段 P1 验收",
        "tags": "[mtable, schema, ux]",
        "depends_on": "[zz9q2w, k7m3n1]",
        "risk": "medium",
        "blocked_reason": "等待下游联调",
        "source": "ai",
        "external_ref": "PR#412",
        "artifact_path": "{\"p\":\"docs/p1.md\",\"k\":\"f\",\"n\":\"设计\"}",
        "phone": "+86 13800138000",
        "email": "alice@focal.app",
        "geo": "{\"l\":\"上海\",\"a\":\"浦东新区\",\"lat\":31.2304,\"lng\":121.4737}",
        "private": "false",
        "custom_unknown_x": "keep-verbatim"
    ]
    let mapped = FocalYAMLRowMapper.yamlToRow(fullYAML, sourceMarkdownPath: "tasks/full-p1.md")
    expect(mapped.cell(FocalMTableColumns.tags) == "mtable, schema, ux", "tags cell must use multiSelect comma format")
    expect(mapped.cell(FocalMTableColumns.members) == "bob, carol", "members cell must use multiSelect comma format")
    expect(mapped.cell(FocalMTableColumns.watchers) == "frank, grace", "watchers cell must use multiSelect comma format")
    expect(mapped.cell(FocalMTableColumns.dependsOn) == "zz9q2w, k7m3n1", "depends_on cell must use multiSelect comma format")
    expect(mapped.cell(FocalMTableColumns.taskType) == "feature", "taskType cell mismatch")
    expect(mapped.cell(FocalMTableColumns.kind) == "task+clip", "col_kind must remain task+clip")
    expect(mapped.cell(FocalMTableColumns.remMin) == "90", "remMin cell mismatch")
    expect(mapped.unknownFrontmatter["custom_unknown_x"] == "keep-verbatim", "unknown key must pass through")

    let rtYAML = FocalYAMLRowMapper.rowToYAML(mapped)
    for (k, v) in fullYAML {
        expect(rtYAML[k] == v, "round-trip mismatch for '\(k)': expected '\(v)', got '\(rtYAML[k] ?? "nil")'")
    }
    expect(rtYAML["col_source_md"] == nil && rtYAML["source_md"] == nil, "col_source_md must never leak into YAML")

    // Verify task_type alias & comma-separated list normalization & negative rem clamping
    let aliasRow = FocalYAMLRowMapper.yamlToRow([
        "task": "Y", "id": "ab3k9m", "title": "Alias Test",
        "task_type": "bug", "parent": "zz9q2w", "tags": "alpha, beta, alpha", "rem": "-15"
    ])
    expect(aliasRow.cell(FocalMTableColumns.taskType) == "bug", "task_type alias must map to col_task_type")
    expect(aliasRow.cell(FocalMTableColumns.parentID) == "zz9q2w", "parent alias must map to parent_id")
    expect(aliasRow.cell(FocalMTableColumns.remMin) == "0", "negative rem must clamp to 0")
    let aliasOut = FocalYAMLRowMapper.rowToYAML(aliasRow)
    expect(aliasOut["type"] == "bug" && aliasOut["task_type"] == nil, "task_type alias must emit canonical type")
    expect(aliasOut["tags"] == "[alpha, beta]", "tags must deduplicate and emit YAML flow list")

    let merged = FocalYAMLRowMapper.mergeIntoYAMLDictionary(
        existing: ["task": "Y", "id": "ab3k9m", "task_type": "ops", "parent": "old001", "keep_z": "yes"],
        row: aliasRow
    )
    expect(merged["type"] == "bug" && merged["task_type"] == nil && merged["parent"] == nil && merged["keep_z"] == "yes", "merge must canonicalize aliases and preserve unknown keys")

    // 3. Persist full 44-column row to TSV & decode back
    let tempVault = fm.temporaryDirectory.appendingPathComponent("focal-p1-mig-\(UUID().uuidString)")
    let tempSidecar = fm.temporaryDirectory.appendingPathComponent("focal-p1-sidecar-\(UUID().uuidString)")
    defer {
        try? fm.removeItem(at: tempVault)
        try? fm.removeItem(at: tempSidecar)
    }
    try fm.createDirectory(at: tempVault, withIntermediateDirectories: true)
    let fullPkg = tempVault.appendingPathComponent("full44.mtable")
    _ = try PackageStore.create(
        at: fullPkg, datasetID: FocalMTableIdentifiers.tasksDatasetID, schema: schema,
        rows: [(id: mapped.rowID, rawCells: mapped.rawCells)],
        views: FocalMTableSchemaBootstrap.taskViewPresets
    )
    let fullLoaded = try LegacyPackageReader.load(at: fullPkg)
    let mData = try Data(contentsOf: fullPkg.appendingPathComponent("manifest.json"))
    let manifest = try JSONDecoder().decode(PackageManifest.self, from: mData)
    let decodedRows = try PackageTSVCodec.decode(
        data: try Data(contentsOf: fullPkg.appendingPathComponent(manifest.dataRefs[0])),
        expectedSchema: fullLoaded.snapshot.schema
    )
    expect(decodedRows.count == 1, "expected 1 full TSV row")
    let tsvRT = FocalYAMLRowMapper.rowToYAML(
        FocalMappedRow(rowID: decodedRows[0].id, rawCells: decodedRows[0].rawCells, unknownFrontmatter: mapped.unknownFrontmatter)
    )
    for (k, v) in fullYAML {
        expect(tsvRT[k] == v, "TSV round-trip mismatch for '\(k)': expected '\(v)', got '\(tsvRT[k] ?? "nil")'")
    }

    // 4. Legacy 5-column focal.mtable + custom column -> idempotent migration preserves rows & custom columns
    let legacyVault = tempVault.appendingPathComponent("legacy-vault")
    let legacyPkg = FocalMTableSchemaBootstrap.packageURL(in: legacyVault)
    let customCol = ColumnDefinition(id: ColumnID("col_user_custom"), name: "用户自定义", typeID: .text)
    let legacySchema = TableSchema(columns: [
        schemaByID[FocalMTableColumns.uid]!,
        schemaByID[FocalMTableColumns.kind]!,
        schemaByID[FocalMTableColumns.title]!,
        schemaByID[FocalMTableColumns.status]!,
        customCol
    ])
    let legacyViews = [
        TableViewConfig(
            id: FocalMTableIdentifiers.lightListViewID, datasetID: FocalMTableIdentifiers.tasksDatasetID,
            name: "轻量清单", kind: .grid, visibleColumnIDs: [FocalMTableColumns.status, FocalMTableColumns.title],
            columnOrder: [FocalMTableColumns.status, FocalMTableColumns.title], frozenColumnCount: 2
        ),
        TableViewConfig(
            id: FocalMTableIdentifiers.projectEngineeringViewID, datasetID: FocalMTableIdentifiers.tasksDatasetID,
            name: "项目工程", kind: .grid, visibleColumnIDs: legacySchema.columns.map(\.id),
            columnOrder: legacySchema.columns.map(\.id), frozenColumnCount: 2
        )
    ]
    let legacyRowID = RowID("TSK20261201000000001-OLD1-001")
    _ = try PackageStore.create(
        at: legacyPkg, datasetID: FocalMTableIdentifiers.tasksDatasetID, schema: legacySchema,
        rows: [(id: legacyRowID, rawCells: [
            FocalMTableColumns.uid: legacyRowID.rawValue,
            FocalMTableColumns.kind: "task",
            FocalMTableColumns.title: "存量旧库任务",
            FocalMTableColumns.status: "doing",
            customCol.id: "keep-custom"
        ])],
        views: legacyViews
    )
    let sidecarPolicy = SidecarLocationPolicy.forHost(
        appIdentifier: "com.focal.app.p1.test",
        applicationSupportRootURL: tempSidecar.appendingPathComponent("AppSupport"),
        cachesRootURL: tempSidecar.appendingPathComponent("Caches")
    )

    let mig1 = try FocalMTableSchemaBootstrap.migrateExistingPackageIfNeeded(at: legacyPkg)
    expect(mig1.addedColumnIDs.count == 40, "expected 40 missing columns added to 5-col legacy schema, got \(mig1.addedColumnIDs.count)")
    expect(mig1.didUpdateViews == true, "expected preset views updated on first migration")

    let boot1 = try FocalMTableSchemaBootstrap.bootstrap(vaultRootURL: legacyVault, sidecarPolicy: sidecarPolicy)
    expect(boot1.didCreate == false, "bootstrap on legacy vault must open existing package")
    let snap1 = await boot1.primaryStore.snapshot
    expect(snap1.schema.columns.count == 45, "expected 44 standard + 1 custom column = 45, got \(snap1.schema.columns.count)")
    expect(snap1.schema.columns.contains(where: { $0.id == customCol.id }), "custom column must be preserved")
    let rows1 = LegacyPackageReader.snapshotRows(snap1)
    expect(rows1.count == 1 && rows1[0].rawCells[FocalMTableColumns.title] == "存量旧库任务" && rows1[0].rawCells[customCol.id] == "keep-custom", "existing row & custom cell must be preserved")

    let loadedViews = try LegacyPackageReader.load(at: legacyPkg).views
    let engView = loadedViews.first { $0.id == FocalMTableIdentifiers.projectEngineeringViewID }!
    expect(Set(FocalMTableColumns.projectEngineeringOrder).isSubset(of: Set(engView.visibleColumnIDs)), "projectEng view must expose all 44 standard columns")
    expect(engView.visibleColumnIDs.contains(customCol.id), "projectEng view must preserve custom column")
    let lightView = loadedViews.first { $0.id == FocalMTableIdentifiers.lightListViewID }!
    expect(lightView.visibleColumnIDs == [FocalMTableColumns.status, FocalMTableColumns.title], "lightList visibleColumnIDs must remain compact")

    // Second migration must be a strict zero-write no-op
    let manifestBefore = try Data(contentsOf: legacyPkg.appendingPathComponent("manifest.json"))
    let mig2 = try FocalMTableSchemaBootstrap.migrateExistingPackageIfNeeded(at: legacyPkg)
    expect(!mig2.didMutate && mig2.addedColumnIDs.isEmpty && !mig2.didUpdateViews, "second migration must be a no-op")
    let manifestAfter = try Data(contentsOf: legacyPkg.appendingPathComponent("manifest.json"))
    expect(manifestBefore == manifestAfter, "idempotent second migration must not rewrite manifest.json")

    // Verify new column write works after migration
    _ = try await boot1.primaryStore.appendAndCommit(operation: .updateCell(rowID: legacyRowID, columnID: FocalMTableColumns.owner, rawValue: "alice"))
    let afterWrite = await boot1.primaryStore.snapshot
    let updatedRow = LegacyPackageReader.snapshotRows(afterWrite).first { $0.id == legacyRowID }!
    expect(updatedRow.rawCells[FocalMTableColumns.owner] == "alice", "new column write after migration must succeed")

    print("Bridge P1 schema & migration CLT verification PASSED (columns=44, roundtrip=OK, legacy-migration=idempotent).")
}

final class TestOutcome: @unchecked Sendable { var error: Error? }
let semaphore = DispatchSemaphore(value: 0)
let outcome = TestOutcome()
Task.detached {
    do { try await run() } catch { outcome.error = error }
    semaphore.signal()
}
if semaphore.wait(timeout: .now() + 30) == .timedOut {
    fputs("FAIL: bridge P1 migration test timed out\n", stderr); exit(1)
}
if let error = outcome.error {
    fputs("FAIL: uncaught error: \(error)\n", stderr); exit(1)
}
SWIFT

SDK_PATH="$(xcrun --show-sdk-path)"
ARCH="$(uname -m)"
TARGET="${ARCH}-apple-macosx15.0"

swiftc \
  -swift-version 6 \
  -strict-concurrency=complete \
  -sdk "$SDK_PATH" \
  -target "$TARGET" \
  -I "$MODULES_OUT" \
  -o "${WORK_DIR}/bridge_p1_test" \
  "${WORK_DIR}/main.swift" \
  "${BUILD_ROOT}/libFocalVaultBridge.a" \
  "${BUILD_ROOT}/libMTableKernel.a" \
  "${BUILD_ROOT}/libFocalCore.a" \
  -lsqlite3

"${WORK_DIR}/bridge_p1_test"
