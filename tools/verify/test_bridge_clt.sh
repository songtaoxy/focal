#!/usr/bin/env bash
set -euo pipefail

# Lightweight CLT verification harness for FocalVaultBridge schema bootstrap & YAML<->Row round-trip.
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
    let repoRoot = URL(fileURLWithPath: CommandLine.arguments[1])
    let schemaURL = repoRoot.appendingPathComponent("ais/schemas/task-frontmatter.schema.json")
    let schemaData = try Data(contentsOf: schemaURL)
    let schemaJSON = try JSONSerialization.jsonObject(with: schemaData) as? [String: Any]
    expect(schemaJSON?["x-focal-schema-version"] as? Int == 3, "schema x-focal-schema-version must be 3")
    let props = schemaJSON?["properties"] as? [String: Any]
    let schemaVProp = props?["schema_v"] as? [String: Any]
    expect(schemaVProp?["default"] as? Int == 3, "schema_v.default must be 3")
    expect(schemaJSON?["additionalProperties"] as? Bool == true, "additionalProperties must stay true")
    for key in ["phone", "email", "geo", "artifact_path"] {
        expect(props?[key] != nil, "schema missing property \(key)")
    }

    // 1. Bootstrap empty vault directory
    let tempVault = fm.temporaryDirectory.appendingPathComponent("focal-bridge-test-\(UUID().uuidString)")
    let tempSidecar = fm.temporaryDirectory.appendingPathComponent("focal-sidecar-test-\(UUID().uuidString)")
    defer {
        try? fm.removeItem(at: tempVault)
        try? fm.removeItem(at: tempSidecar)
    }
    let sidecarPolicy = SidecarLocationPolicy.forHost(
        appIdentifier: "com.focal.app.test",
        applicationSupportRootURL: tempSidecar.appendingPathComponent("AppSupport"),
        cachesRootURL: tempSidecar.appendingPathComponent("Caches")
    )

    let first = try FocalMTableSchemaBootstrap.bootstrap(vaultRootURL: tempVault, sidecarPolicy: sidecarPolicy)
    expect(first.didCreate == true, "first bootstrap must create package")
    expect(fm.fileExists(atPath: first.packageURL.appendingPathComponent("manifest.json").path), "manifest.json missing")
    expect(fm.fileExists(atPath: first.packageURL.appendingPathComponent("tables.json").path), "tables.json missing")
    expect(!first.graphCacheDatabaseURL.path.hasPrefix(first.packageURL.path), "graph cache must stay outside .mtable")
    expect(!first.bookmarkDatabaseURL.path.hasPrefix(first.packageURL.path), "bookmarks must stay outside .mtable")

    let tableIDs = Set(first.catalog.tables.map(\.id))
    expect(tableIDs == Set(["primary", "tbl_projects", "tbl_analytics", "tbl_contacts"]), "unexpected tables: \(tableIDs)")

    let primaryLoaded = try LegacyPackageReader.load(at: first.packageURL)
    let viewNames = Set(primaryLoaded.views.map(\.name))
    expect(viewNames.contains("轻量清单") && viewNames.contains("项目工程"), "missing built-in view presets: \(viewNames)")
    expect(primaryLoaded.snapshot.schema.columns.count == 44, "expected 44 task columns, got \(primaryLoaded.snapshot.schema.columns.count)")

    // 2. Idempotent re-open
    let second = try FocalMTableSchemaBootstrap.bootstrap(vaultRootURL: tempVault, sidecarPolicy: sidecarPolicy)
    expect(second.didCreate == false, "second bootstrap must be idempotent")
    expect(second.catalog.tables.count == 4, "reopen must preserve 4 tables")

    // 3. ID validation (MTable uniqueID + legacy 6-char Crockford)
    let uniqueID = "TSK20261226120000123-MAC1-001"
    let legacyID = "ab3k9m"
    expect(FocalYAMLRowMapper.isValidTaskID(uniqueID), "MTable uniqueID must validate")
    expect(FocalYAMLRowMapper.isValidTaskID(legacyID), "legacy 6-char Crockford ID must validate")
    expect(!FocalYAMLRowMapper.isValidTaskID("invalid!"), "invalid ID must be rejected")

    // 4. Full 21-column YAML <-> Row round-trip + unknown keys passthrough
    let fullYAML: [String: String] = [
        "task": "Y",
        "clip": "Y",
        "schema_v": "3",
        "id": uniqueID,
        "title": "验证 Schema v3 双向映射",
        "parent_id": legacyID,
        "project_id": "PRJ20261226120000001-MAC1-000",
        "status": "doing",
        "priority": "p1",
        "progress": "65",
        "weight": "2",
        "start": "2026-12-26",
        "due": "2026-12-30",
        "sched": "2026-12-27",
        "done": "2026-12-29T18:30:00Z",
        "est": "120",
        "act": "45",
        "artifact_path": "{\"p\":\"docs/spec.pdf\",\"k\":\"f\",\"n\":\"设计稿\"}",
        "phone": "+86 13800138000",
        "email": "dev@focal.app",
        "geo": "{\"l\":\"总部\",\"a\":\"上海市浦东新区\",\"lat\":31.2304,\"lng\":121.4737}",
        "private": "true",
        "url": "https://example.com/ref",
        "site": "example.com",
        "custom_extra": "keep-me-verbatim"
    ]
    let mapped = FocalYAMLRowMapper.yamlToRow(fullYAML, sourceMarkdownPath: "inbox/verify.md")
    expect(mapped.cell(FocalMTableColumns.sourceMD) == "inbox/verify.md", "col_source_md must store source md path")
    expect(mapped.cell(FocalMTableColumns.kind) == "task+clip", "col_kind must detect task+clip")
    expect(mapped.unknownFrontmatter["url"] == "https://example.com/ref", "unknown url must be retained")
    expect(mapped.unknownFrontmatter["custom_extra"] == "keep-me-verbatim", "unknown custom_extra must be retained")

    let roundTripped = FocalYAMLRowMapper.rowToYAML(mapped)
    expect(roundTripped["col_source_md"] == nil && roundTripped["source_md"] == nil, "col_source_md must not write back to YAML")
    for (k, v) in fullYAML {
        expect(roundTripped[k] == v, "round-trip mismatch for key '\(k)': expected '\(v)', got '\(roundTripped[k] ?? "nil")'")
    }

    // 5. Legacy `parent` alias -> canonical `parent_id`, and TSV storage round-trip
    let legacyRow = FocalYAMLRowMapper.yamlToRow(["task": "Y", "id": legacyID, "title": "Legacy", "parent": "zz9q2w"])
    let legacyYAML = FocalYAMLRowMapper.rowToYAML(legacyRow)
    expect(legacyYAML["parent_id"] == "zz9q2w" && legacyYAML["parent"] == nil, "legacy parent must normalize to parent_id")

    let patched = FocalYAMLRowMapper.mergeIntoYAMLDictionary(
        existing: ["task": "Y", "id": uniqueID, "parent": "old001", "keep_ext": "ok"],
        row: mapped
    )
    expect(patched["keep_ext"] == "ok" && patched["parent"] == nil && patched["parent_id"] == legacyID, "incremental merge failed")

    let storeURL = tempVault.appendingPathComponent("roundtrip.mtable")
    _ = try PackageStore.create(
        at: storeURL,
        datasetID: FocalMTableIdentifiers.tasksDatasetID,
        schema: FocalMTableSchemaBootstrap.tasksSchema,
        rows: [(id: mapped.rowID, rawCells: mapped.rawCells)],
        views: FocalMTableSchemaBootstrap.taskViewPresets
    )
    let reopened = try LegacyPackageReader.load(at: storeURL)
    expect(reopened.snapshot.rowCount == 1, "expected 1 persisted row")
    let manifestData = try Data(contentsOf: storeURL.appendingPathComponent("manifest.json"))
    let manifest = try JSONDecoder().decode(PackageManifest.self, from: manifestData)
    let dataURL = storeURL.appendingPathComponent(manifest.dataRefs[0])
    let decodedRows = try PackageTSVCodec.decode(data: try Data(contentsOf: dataURL), expectedSchema: reopened.snapshot.schema)
    expect(decodedRows.count == 1, "expected 1 decoded TSV row")
    let persistedYAML = FocalYAMLRowMapper.rowToYAML(
        FocalMappedRow(rowID: decodedRows[0].id, rawCells: decodedRows[0].rawCells, unknownFrontmatter: mapped.unknownFrontmatter)
    )
    for (k, v) in fullYAML {
        expect(persistedYAML[k] == v, "TSV round-trip mismatch for '\(k)': expected '\(v)', got '\(persistedYAML[k] ?? "nil")'")
    }

    // 6. FocalPathResolver four-step chain (absolute, ~, relative, cross-machine, escape, ID self-heal, .icloud)
    let pathVault = fm.temporaryDirectory.appendingPathComponent("focal-path-vault-\(UUID().uuidString)")
    let fakeHome = fm.temporaryDirectory.appendingPathComponent("focal-fake-home-\(UUID().uuidString)")
    let outsideDir = fm.temporaryDirectory.appendingPathComponent("focal-outside-\(UUID().uuidString)")
    defer {
        try? fm.removeItem(at: pathVault)
        try? fm.removeItem(at: fakeHome)
        try? fm.removeItem(at: outsideDir)
    }
    try fm.createDirectory(at: pathVault.appendingPathComponent("tasks"), withIntermediateDirectories: true)
    try fm.createDirectory(at: pathVault.appendingPathComponent("archive"), withIntermediateDirectories: true)
    try fm.createDirectory(at: fakeHome.appendingPathComponent("docs"), withIntermediateDirectories: true)
    try fm.createDirectory(at: outsideDir, withIntermediateDirectories: true)

    let taskFile = pathVault.appendingPathComponent("tasks/hello.md")
    try Data("# hi\n".utf8).write(to: taskFile)
    let homeFile = fakeHome.appendingPathComponent("docs/ref.md")
    try Data("# ref\n".utf8).write(to: homeFile)
    let secretFile = outsideDir.appendingPathComponent("secret.md")
    try Data("top-secret".utf8).write(to: secretFile)
    let symlinkEscape = pathVault.appendingPathComponent("tasks/link-out.md")
    try fm.createSymbolicLink(at: symlinkEscape, withDestinationURL: secretFile)

    let rAbs = FocalPathResolver.resolve(taskFile.path, vaultRootURL: pathVault)
    expect(rAbs.matchedStrategy == .absolute && rAbs.pendingCorrectionPath == nil, "Step 1 absolute path failed: \(rAbs)")

    let rTilde = FocalPathResolver.resolve("~/docs/ref.md", vaultRootURL: pathVault, homeDirectoryProvider: { fakeHome.path })
    expect(rTilde.matchedStrategy == .absolute && rTilde.resolvedURL?.standardizedFileURL.path == homeFile.standardizedFileURL.path, "Step 1 ~ expansion failed: \(rTilde)")

    let rRel = FocalPathResolver.resolve("./tasks/hello.md", vaultRootURL: pathVault)
    expect(rRel.matchedStrategy == .relative && rRel.resolvedURL?.standardizedFileURL.path == taskFile.standardizedFileURL.path, "Step 2a relative path failed: \(rRel)")

    let rCross = FocalPathResolver.resolve("/Users/other-machine/OldVault/tasks/hello.md", vaultRootURL: pathVault)
    expect(rCross.matchedStrategy == .crossMachineSuffixFallback && rCross.pendingCorrectionPath == "tasks/hello.md", "Step 2b cross-machine suffix failed: \(rCross)")

    let rEscape1 = FocalPathResolver.resolve("../secret.md", vaultRootURL: pathVault)
    let rEscape2 = FocalPathResolver.resolve("tasks/../../secret.md", vaultRootURL: pathVault)
    let rEscapeSym = FocalPathResolver.resolve("tasks/link-out.md", vaultRootURL: pathVault)
    if case .rejectedPathEscape = rEscape1 {} else { expect(false, "expected .. escape rejection, got \(rEscape1)") }
    if case .rejectedPathEscape = rEscape2 {} else { expect(false, "expected nested .. escape rejection, got \(rEscape2)") }
    if case .rejectedPathEscape = rEscapeSym {} else { expect(false, "expected symlink escape rejection, got \(rEscapeSym)") }

    // Step 3: uniqueID & legacy 6-char Crockford prefix self-heal (O(1) memory index)
    let movedUniqueID = "TSK20261226150000001-MAC1-007"
    let movedFile = pathVault.appendingPathComponent("archive/\(movedUniqueID)_renamed.md")
    try Data("# moved\n".utf8).write(to: movedFile)
    let movedLegacyID = "k9m2p7"
    let movedLegacyFile = pathVault.appendingPathComponent("archive/\(movedLegacyID)-legacy.md")
    try Data("# legacy moved\n".utf8).write(to: movedLegacyFile)

    let prefixIndex = FocalIDPrefixIndex.build(vaultRootURL: pathVault)
    expect(prefixIndex.count == 2, "expected 2 indexed IDs, got \(prefixIndex.count)")
    let rHealed = FocalPathResolver.resolve("tasks/\(movedUniqueID)_old.md", recordID: movedUniqueID, vaultRootURL: pathVault, idIndex: prefixIndex)
    expect(rHealed.matchedStrategy == .idPrefixSelfHeal && rHealed.pendingCorrectionPath == "archive/\(movedUniqueID)_renamed.md", "Step 3 uniqueID self-heal failed: \(rHealed)")
    let rLegacyHealed = FocalPathResolver.resolve("tasks/\(movedLegacyID)_before.md", vaultRootURL: pathVault, idIndex: prefixIndex)
    expect(rLegacyHealed.matchedStrategy == .idPrefixSelfHeal && rLegacyHealed.pendingCorrectionPath == "archive/\(movedLegacyID)-legacy.md", "Step 3 legacy ID self-heal failed: \(rLegacyHealed)")

    // Ensure Step 3 ignores out-of-vault URLs registered in the index
    let evilID = "TSK20261226150000002-MAC1-008"
    prefixIndex.register(id: evilID, url: secretFile)
    let rEvil = FocalPathResolver.resolve("tasks/\(evilID)_x.md", recordID: evilID, vaultRootURL: pathVault, idIndex: prefixIndex)
    if case .missing = rEvil {} else { expect(false, "Step 3 must ignore outside-vault index entry, got \(rEvil)") }

    // Step 4: .icloud placeholder detection triggers callback and never silently creates empty file
    let cloudExpected = pathVault.appendingPathComponent("tasks/cloud-note.md")
    let cloudPlaceholder = pathVault.appendingPathComponent("tasks/.cloud-note.md.icloud")
    try Data("stub".utf8).write(to: cloudPlaceholder)
    var triggeredPlaceholders: [URL] = []
    let rCloud = FocalPathResolver.resolve("tasks/cloud-note.md", vaultRootURL: pathVault, idIndex: prefixIndex, triggerICloudDownload: true) { triggeredPlaceholders.append($0) }
    expect(rCloud.isICloudDownloading && triggeredPlaceholders.count == 1 && triggeredPlaceholders[0].lastPathComponent == ".cloud-note.md.icloud", "Step 4 iCloud probe failed: \(rCloud)")
    expect(!fm.fileExists(atPath: cloudExpected.path), "Step 4 must never create an empty placeholder target file")

    let missingExpected = pathVault.appendingPathComponent("tasks/never-existed.md")
    let rMissing = FocalPathResolver.resolve("tasks/never-existed.md", vaultRootURL: pathVault, idIndex: prefixIndex)
    if case .missing = rMissing {} else { expect(false, "expected .missing, got \(rMissing)") }
    expect(!fm.fileExists(atPath: missingExpected.path), "missing file must never be silently created")

    // 7. V3VaultToMTableMigrator lossless & idempotent import
    let migVault = fm.temporaryDirectory.appendingPathComponent("focal-mig-vault-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: migVault) }
    try fm.createDirectory(at: migVault.appendingPathComponent("projects/alpha"), withIntermediateDirectories: true)
    try fm.createDirectory(at: migVault.appendingPathComponent("projects/beta"), withIntermediateDirectories: true)
    try fm.createDirectory(at: migVault.appendingPathComponent("inbox"), withIntermediateDirectories: true)

    let projAlphaBytes = Data("---\nid: prj001\ntitle: Alpha Project\nstatus: active\n---\n\nAlpha body stays untouched.\n".utf8)
    let projAlphaURL = migVault.appendingPathComponent("projects/alpha/focal_project.md")
    try projAlphaBytes.write(to: projAlphaURL)

    let projBetaBytes = Data("---\ntitle: Beta Project\nstatus: active\n---\n\nBeta body verbatim.\n".utf8)
    let projBetaURL = migVault.appendingPathComponent("projects/beta/focal_project.md")
    try projBetaBytes.write(to: projBetaURL)

    let taskLegacyBytes = Data("---\ntask: Y\nid: ab3k9m\ntitle: Legacy Task\nstatus: todo\nkeep_me: \"raw:value\"\n---\n\nBody exact bytes.\n".utf8)
    let taskLegacyURL = migVault.appendingPathComponent("inbox/legacy-task.md")
    try taskLegacyBytes.write(to: taskLegacyURL)

    let taskNoIDBytes = Data("---\ntask: Y\ntitle: Missing ID Task\npriority: p1\nunknown_key: preserve-me\n---\n\nDo not alter body!\n".utf8)
    let taskNoIDURL = migVault.appendingPathComponent("inbox/no-id-task.md")
    try taskNoIDBytes.write(to: taskNoIDURL)

    let clipNoIDBytes = Data("---\nclip: Y\ntitle: Saved Article\nurl: https://example.com/a\n---\n\nClipped body.\n".utf8)
    let clipNoIDURL = migVault.appendingPathComponent("inbox/clip.md")
    try clipNoIDBytes.write(to: clipNoIDURL)

    let plainBytes = Data("# Plain Note\n\nJust markdown, no frontmatter.\n".utf8)
    let plainURL = migVault.appendingPathComponent("inbox/plain.md")
    try plainBytes.write(to: plainURL)

    let migReport1 = try await V3VaultToMTableMigrator.migrate(vaultRootURL: migVault, sidecarPolicy: sidecarPolicy)
    expect(migReport1.errors.isEmpty, "migration errors: \(migReport1.errors)")
    expect(migReport1.scannedMarkdownCount == 6, "expected 6 markdown files, got \(migReport1.scannedMarkdownCount)")
    expect(migReport1.skippedPlainNoteCount == 1, "expected 1 plain note skipped, got \(migReport1.skippedPlainNoteCount)")
    expect(migReport1.importedTaskCount == 3, "expected 3 imported tasks/clips, got \(migReport1.importedTaskCount)")
    expect(migReport1.importedProjectCount == 2, "expected 2 imported projects, got \(migReport1.importedProjectCount)")
    expect(migReport1.healedTaskIDCount == 2, "expected 2 healed task/clip IDs, got \(migReport1.healedTaskIDCount)")
    expect(migReport1.healedProjectIDCount == 1, "expected 1 healed project ID, got \(migReport1.healedProjectIDCount)")

    // Verify zero tampering for plain note and files with existing 6-char Crockford ID
    try expect(Data(contentsOf: projAlphaURL) == projAlphaBytes, "existing project ID file must be byte-identical")
    try expect(Data(contentsOf: taskLegacyURL) == taskLegacyBytes, "existing task ID file must be byte-identical")
    try expect(Data(contentsOf: plainURL) == plainBytes, "plain note must be byte-identical")
    expect(!migReport1.modifiedMarkdownPaths.contains("inbox/legacy-task.md"), "legacy task must not appear in modifiedMarkdownPaths")
    expect(!migReport1.modifiedMarkdownPaths.contains("projects/alpha/focal_project.md"), "legacy project must not appear in modifiedMarkdownPaths")

    // Verify atomic ID heal preserved body & unknown keys verbatim
    let healedTaskText = String(decoding: try Data(contentsOf: taskNoIDURL), as: UTF8.self)
    expect(healedTaskText.contains("id: TSK") && healedTaskText.contains("unknown_key: preserve-me") && healedTaskText.hasSuffix("Do not alter body!\n"), "healed task content corrupted: \(healedTaskText)")
    let healedProjText = String(decoding: try Data(contentsOf: projBetaURL), as: UTF8.self)
    expect(healedProjText.contains("id: PRJ") && healedProjText.hasSuffix("Beta body verbatim.\n"), "healed project content corrupted: \(healedProjText)")

    // Verify focal.mtable contents
    let migPrimary = try LegacyPackageReader.load(at: migReport1.packageURL)
    expect(migPrimary.snapshot.rowCount == 3, "expected 3 rows in focal.mtable primary, got \(migPrimary.snapshot.rowCount)")
    let migCatalog = try PackageMultiTableStore.loadCatalog(at: migReport1.packageURL)
    let migProjEntry = migCatalog.entry(id: FocalMTableIdentifiers.projectsTableID)!
    let migProjLoaded = try PackageMultiTableStore.loadTable(entry: migProjEntry, in: migReport1.packageURL)
    expect(migProjLoaded.snapshot.rowCount == 2, "expected 2 rows in tbl_projects, got \(migProjLoaded.snapshot.rowCount)")

    // Re-run migration: strictly idempotent
    let migReport2 = try await V3VaultToMTableMigrator.migrate(vaultRootURL: migVault, sidecarPolicy: sidecarPolicy)
    expect(migReport2.errors.isEmpty, "second migration errors: \(migReport2.errors)")
    expect(migReport2.importedTaskCount == 0 && migReport2.skippedExistingTaskCount == 3, "task import not idempotent: \(migReport2)")
    expect(migReport2.importedProjectCount == 0 && migReport2.skippedExistingProjectCount == 2, "project import not idempotent: \(migReport2)")
    expect(migReport2.healedTaskIDCount == 0 && migReport2.healedProjectIDCount == 0 && migReport2.modifiedMarkdownPaths.isEmpty, "second migration must not modify any .md")

    // 8. P4 bidirectional anti-loop watermark sync coordinator stress & fault-injection tests
    let syncVault = fm.temporaryDirectory.appendingPathComponent("focal-sync-test-\(UUID().uuidString)")
    let syncVaultMoved = fm.temporaryDirectory.appendingPathComponent("focal-sync-moved-\(UUID().uuidString)")
    let syncSidecar = fm.temporaryDirectory.appendingPathComponent("focal-sync-sidecar-\(UUID().uuidString)")
    defer {
        try? fm.removeItem(at: syncVault)
        try? fm.removeItem(at: syncVaultMoved)
        try? fm.removeItem(at: syncSidecar)
    }
    let syncTasksDir = syncVault.appendingPathComponent("tasks", isDirectory: true)
    try fm.createDirectory(at: syncTasksDir, withIntermediateDirectories: true)
    let syncPolicy = SidecarLocationPolicy.forHost(
        appIdentifier: "com.focal.app.sync.test",
        applicationSupportRootURL: syncSidecar.appendingPathComponent("AppSupport"),
        cachesRootURL: syncSidecar.appendingPathComponent("Caches")
    )
    let fastStorage = StoragePolicyConfig(durabilityMode: .relaxedForBatchOrTesting)
    let coordinator = try await VaultSyncCoordinator.open(
        vaultRootURL: syncVault, sidecarPolicy: syncPolicy, storagePolicy: fastStorage
    )

    let syncID = "TSK20261226150000001-SYNC-001"
    let syncMDURL = syncTasksDir.appendingPathComponent("alpha.md")
    let initialBody = "\n# 正文内容\n\n这是**不可被破坏**的正文。\n"
    let initialHeader = "---\ntask: Y\nschema_v: 3\nid: \(syncID)\ntitle: 同步压测任务\nstatus: todo\npriority: p2\ncustom_keep: \"preserve-me\"\n---\n"
    try Data((initialHeader + initialBody).utf8).write(to: syncMDURL)
    let initialBodySHA = VaultSyncWatermarkStore.sha256Hex(of: Data(initialBody.utf8))

    // Initial ingest + watermark check outside `.mtable`
    let ing0 = try await coordinator.ingestMarkdown(at: syncMDURL)
    if case .inserted(let rid, _) = ing0 { expect(rid.rawValue == syncID, "unexpected inserted id \(rid)") }
    else { expect(false, "expected .inserted, got \(ing0)") }
    let wmDBPath = await coordinator.watermarks.databaseURL.path
    expect(!wmDBPath.hasPrefix(syncVault.appendingPathComponent("focal.mtable").path),
           "watermark sqlite must stay outside .mtable")

    // Headless lightweight todo (empty col_source_md -> 0 .md created)
    let headlessID = try await coordinator.insertLightweightTodo(title: "无文件待办")
    let headlessRes = try await coordinator.applyMTableEdit(rowID: headlessID, updates: [FocalMTableColumns.status: "done"])
    expect(headlessRes == .skippedNoSourceFile(rowID: headlessID), "headless todo must skip file write")
    let mdAfterHeadless = (try? fm.contentsOfDirectory(atPath: syncTasksDir.path)) ?? []
    expect(mdAfterHeadless == ["alpha.md"], "headless todo must not create any .md file: \(mdAfterHeadless)")

    // 1,000 alternating edits: 500 MTable status/priority updates + 500 .md pure body edits (with echo re-ingest)
    let syncRowID = RowID(syncID)
    let statuses = ["todo", "doing", "blocked", "done", "canceled"]
    for i in 0..<500 {
        // (a) MTable edit -> YAML header patch -> verify body SHA-256 unchanged & echo re-ingest yields 0 WAL growth
        let nextStatus = statuses[i % statuses.count]
        let nextPrio = "p\(i % 4)"
        let writeRes = try await coordinator.applyMTableEdit(
            rowID: syncRowID,
            updates: [FocalMTableColumns.status: nextStatus, FocalMTableColumns.priority: nextPrio]
        )
        switch writeRes {
        case .written, .unchanged: break
        default: expect(false, "iteration \(i) unexpected write result: \(writeRes)")
        }
        let walAfterWrite = await coordinator.walByteSize()
        let echoRes = try await coordinator.ingestMarkdown(at: syncMDURL)
        if case .skippedUnchangedYAML = echoRes {} else { expect(false, "iteration \(i) echo not suppressed: \(echoRes)") }
        let walAfterEcho = await coordinator.walByteSize()
        expect(walAfterEcho == walAfterWrite, "iteration \(i) echo caused WAL growth: \(walAfterWrite) -> \(walAfterEcho)")

        // (b) Pure Markdown body edit -> verify body preserved & 0 WAL growth on ingest
        let updatedBody = "\n# 正文第 \(i) 版\n\n保持顶部 YAML 头与未知键不变。\n"
        let currentRaw = try Data(contentsOf: syncMDURL)
        let currentText = String(decoding: currentRaw, as: UTF8.self)
        guard let closeRange = currentText.range(of: "\n---\n") else { expect(false, "missing closing ---"); return }
        let currentHeader = String(currentText[..<closeRange.upperBound])
        try Data((currentHeader + updatedBody).utf8).write(to: syncMDURL, options: .atomic)
        let expectedBodySHA = VaultSyncWatermarkStore.sha256Hex(of: Data(updatedBody.utf8))

        let walBeforeBodyIngest = await coordinator.walByteSize()
        let bodyIngest = try await coordinator.ingestMarkdown(at: syncMDURL)
        if case .skippedUnchangedYAML = bodyIngest {} else { expect(false, "body edit should skip YAML ingest: \(bodyIngest)") }
        let walAfterBodyIngest = await coordinator.walByteSize()
        expect(walAfterBodyIngest == walBeforeBodyIngest, "pure body edit caused WAL growth: \(walBeforeBodyIngest) -> \(walAfterBodyIngest)")

        // Spot-check body SHA-256 and unknown key retention periodically (and on final iteration)
        if i == 0 || i == 499 || i % 100 == 0 {
            let verifyText = try String(contentsOf: syncMDURL, encoding: .utf8)
            expect(verifyText.contains("custom_keep: \"preserve-me\""), "unknown key dropped at iter \(i)")
            guard let vClose = verifyText.range(of: "\n---\n") else { expect(false, "missing --- at iter \(i)"); return }
            let actualBodySHA = VaultSyncWatermarkStore.sha256Hex(of: Data(verifyText[vClose.upperBound...].utf8))
            expect(actualBodySHA == expectedBodySHA, "body SHA changed at iter \(i)")
        }
    }
    expect(initialBodySHA != "", "initial body SHA captured")

    // Rename & move into subdirectory (same inode + id) -> row preserved, col_source_md updated
    let nestedDir = syncTasksDir.appendingPathComponent("sub/deep", isDirectory: true)
    try fm.createDirectory(at: nestedDir, withIntermediateDirectories: true)
    let movedMDURL = nestedDir.appendingPathComponent("alpha-renamed.md")
    try fm.moveItem(at: syncMDURL, to: movedMDURL)
    let moveReport = try await coordinator.ingestMarkdownChanges()
    expect(moveReport.errors.isEmpty && moveReport.movedCount == 1, "expected 1 move without errors: \(moveReport)")
    let rowsAfterMove = LegacyPackageReader.snapshotRows(await coordinator.store.snapshot)
    expect(rowsAfterMove.count == 2, "move must not delete or duplicate rows, got \(rowsAfterMove.count)")
    let movedRow = rowsAfterMove.first { $0.id == syncRowID }
    expect(movedRow?.rawCells[FocalMTableColumns.sourceMD] == "tasks/sub/deep/alpha-renamed.md", "col_source_md not healed after move")

    // iCloud `.icloud` placeholder -> dirty_to_md=1 + offline conflict converges to .mtable
    let cloudID = "TSK20261226150000002-ICLD-001"
    let cloudFile = syncTasksDir.appendingPathComponent("cloud-task.md")
    let syncCloudPlaceholder = syncTasksDir.appendingPathComponent(".cloud-task.md.icloud")
    try Data("---\ntask: Y\nid: \(cloudID)\ntitle: 云端任务\nstatus: todo\n---\n\nCloud body\n".utf8).write(to: cloudFile)
    _ = try await coordinator.ingestMarkdown(at: cloudFile)
    try fm.moveItem(at: cloudFile, to: syncCloudPlaceholder)
    let cloudDeferred = try await coordinator.applyMTableEdit(rowID: RowID(cloudID), updates: [FocalMTableColumns.status: "done"])
    if case .deferredICloudPlaceholder = cloudDeferred {} else { expect(false, "expected .deferredICloudPlaceholder, got \(cloudDeferred)") }
    let cloudWM1 = try await coordinator.watermarks.record(forRowID: cloudID)
    expect(cloudWM1?.dirtyToMD == true, "dirty_to_md must be true for iCloud placeholder")

    // Materialize stale file -> conflict ingest keeps .mtable winner -> flush writes status: done and clears dirty_to_md
    try fm.moveItem(at: syncCloudPlaceholder, to: cloudFile)
    // Simulate stale YAML content arriving from another device
    try Data("---\ntask: Y\nid: \(cloudID)\ntitle: 云端任务\nstatus: doing\n---\n\nCloud body\n".utf8).write(to: cloudFile, options: .atomic)
    let conflictRes = try await coordinator.ingestMarkdown(at: cloudFile)
    if case .skippedConflictTableWins = conflictRes {} else { expect(false, "expected table-wins conflict resolution, got \(conflictRes)") }
    let flushed = try await coordinator.flushPendingToMarkdown()
    expect(flushed.count == 1, "expected 1 flushed dirty record")
    let cloudWM2 = try await coordinator.watermarks.record(forRowID: cloudID)
    expect(cloudWM2?.dirtyToMD == false, "dirty_to_md must clear after flush")
    let cloudFinal = try String(contentsOf: cloudFile, encoding: .utf8)
    expect(cloudFinal.contains("status: done"), "flushed cloud file must converge to MTable status: done")

    // Whole-Vault move + cross-machine suffix fallback 100% hit
    let legacyAbsPath = "/Users/other-mac/old-root/tasks/sub/deep/alpha-renamed.md"
    _ = try await coordinator.store.appendAndCommit(
        operation: .updateCell(rowID: syncRowID, columnID: FocalMTableColumns.sourceMD, rawValue: legacyAbsPath)
    )
    try fm.moveItem(at: syncVault, to: syncVaultMoved)
    let movedCoord = try await VaultSyncCoordinator.open(
        vaultRootURL: syncVaultMoved, sidecarPolicy: syncPolicy, storagePolicy: fastStorage
    )
    let healedVaultMove = try await movedCoord.resolveAndHealPath(forRowID: syncRowID)
    expect(healedVaultMove.matchedStrategy == .crossMachineSuffixFallback, "expected suffix fallback after Vault move, got \(healedVaultMove)")
    expect(healedVaultMove.pendingCorrectionPath == "tasks/sub/deep/alpha-renamed.md", "expected healed rel path after Vault move")

    // P2: People fields YAML human-readable round-trip & VaultSyncCoordinator write-back
    let ownerRef = FocalContactReferenceCodec.encode(
        FocalContactReferenceCodec.makeTarget(rowID: RowID("CNT-OWNER-001"), name: "张三")
    )
    let reporterRef = FocalContactReferenceCodec.encode(
        FocalContactReferenceCodec.makeTarget(rowID: RowID("CNT-REPORTER-001"), name: "李四")
    )
    let reviewerRef = FocalContactReferenceCodec.encode(
        FocalContactReferenceCodec.makeTarget(rowID: RowID("CNT-REVIEWER-001"), name: "王五")
    )
    let emptyFallbackRef = FocalContactReferenceCodec.encode(
        ReferenceTarget(
            providerID: FocalContactReferenceCodec.providerID,
            workspaceID: FocalContactReferenceCodec.defaultWorkspaceID,
            objectType: FocalContactReferenceCodec.objectType,
            objectID: "CNT-EMPTY-001",
            fallbackTitle: ""
        )
    )
    let peopleRow = FocalMappedRow(
        rowID: RowID("TSK-PEOPLE-001"),
        rawCells: [
            FocalMTableColumns.uid: "TSK20261228180000001-PPL1-001",
            FocalMTableColumns.kind: "task",
            FocalMTableColumns.title: "人员引用映射校验",
            FocalMTableColumns.owner: ownerRef,
            FocalMTableColumns.reporter: reporterRef,
            FocalMTableColumns.reviewer: reviewerRef,
            FocalMTableColumns.members: "alice, bob",
            FocalMTableColumns.watchers: "carol, dave"
        ]
    )
    let peopleYAML = FocalYAMLRowMapper.rowToYAML(peopleRow)
    expect(peopleYAML["owner"] == "张三", "owner ReferenceTarget must export fallbackTitle, got \(peopleYAML["owner"] ?? "nil")")
    expect(peopleYAML["reporter"] == "李四", "reporter ReferenceTarget must export fallbackTitle, got \(peopleYAML["reporter"] ?? "nil")")
    expect(peopleYAML["reviewer"] == "王五", "reviewer ReferenceTarget must export fallbackTitle, got \(peopleYAML["reviewer"] ?? "nil")")
    expect(peopleYAML["members"] == "[alice, bob]", "members must export YAML list, got \(peopleYAML["members"] ?? "nil")")
    expect(peopleYAML["watchers"] == "[carol, dave]", "watchers must export YAML list, got \(peopleYAML["watchers"] ?? "nil")")
    expect(!(peopleYAML["owner"] ?? "").contains("{"), "owner YAML must not contain JSON")

    let emptyFallbackYAML = FocalYAMLRowMapper.rowToYAML(FocalMappedRow(
        rowID: RowID("TSK-PEOPLE-002"),
        rawCells: [FocalMTableColumns.owner: emptyFallbackRef]
    ))
    expect(emptyFallbackYAML["owner"] == "CNT-EMPTY-001", "empty fallbackTitle must fall back to objectID")

    let resolvedContactRows: [(id: RowID, rawCells: [ColumnID: String?])] = [
        (id: RowID("CNT-OWNER-001"), rawCells: [FocalMTableColumns.contactName: "张大三", FocalMTableColumns.contactHandle: "@zhang"])
    ]
    let resolvedYAML = FocalYAMLRowMapper.rowToYAML(peopleRow, contactRows: resolvedContactRows)
    expect(resolvedYAML["owner"] == "张大三", "resolved contactRows must override stale fallbackTitle")

    let plainPeopleRow = FocalYAMLRowMapper.yamlToRow([
        "task": "Y",
        "id": "TSK20261228180000002-PPL1-001",
        "title": "无通讯录纯文本兼容",
        "owner": "alice",
        "reporter": "bob",
        "reviewer": "carol",
        "members": "[alice, bob]",
        "watchers": "[dave, eve]"
    ])
    expect(plainPeopleRow.cell(FocalMTableColumns.owner) == "alice", "plain owner must stay compatible")
    expect(plainPeopleRow.cell(FocalMTableColumns.reporter) == "bob", "plain reporter must stay compatible")
    expect(plainPeopleRow.cell(FocalMTableColumns.reviewer) == "carol", "plain reviewer must stay compatible")
    expect(plainPeopleRow.cell(FocalMTableColumns.members) == "alice, bob", "YAML list members must normalize")
    expect(plainPeopleRow.cell(FocalMTableColumns.watchers) == "dave, eve", "YAML list watchers must normalize")
    let plainBack = FocalYAMLRowMapper.rowToYAML(plainPeopleRow)
    expect(plainBack["owner"] == "alice" && plainBack["members"] == "[alice, bob]", "plain people round-trip mismatch")

    let peopleID = "TSK20261228180000003-PPL1-001"
    let peopleMDURL = syncVaultMoved.appendingPathComponent("tasks/people-sync.md")
    try Data("---\ntask: Y\nid: \(peopleID)\ntitle: 人员写回测试\nowner: old_owner\n---\n\nPeople body\n".utf8).write(to: peopleMDURL)
    let peopleIngest = try await movedCoord.ingestMarkdown(at: peopleMDURL)
    if case .inserted = peopleIngest {} else { expect(false, "expected people-sync.md inserted, got \(peopleIngest)") }
    let peopleWrite = try await movedCoord.applyMTableEdit(
        rowID: RowID(peopleID),
        updates: [
            FocalMTableColumns.owner: ownerRef,
            FocalMTableColumns.reporter: reporterRef,
            FocalMTableColumns.reviewer: reviewerRef,
            FocalMTableColumns.members: "alice, bob",
            FocalMTableColumns.watchers: "carol, dave"
        ]
    )
    if case .written = peopleWrite {} else { expect(false, "expected people write-back .written, got \(peopleWrite)") }
    let peopleMDText = try String(contentsOf: peopleMDURL, encoding: .utf8)
    expect(peopleMDText.contains("owner: 张三"), "write-back missing owner: 张三\n\(peopleMDText)")
    expect(peopleMDText.contains("reporter: 李四"), "write-back missing reporter: 李四\n\(peopleMDText)")
    expect(peopleMDText.contains("reviewer: 王五"), "write-back missing reviewer: 王五\n\(peopleMDText)")
    expect(peopleMDText.contains("members: \"[alice, bob]\""), "write-back missing members\n\(peopleMDText)")
    expect(peopleMDText.contains("watchers: \"[carol, dave]\""), "write-back missing watchers\n\(peopleMDText)")
    expect(!peopleMDText.contains("tbl_contacts") && !peopleMDText.contains("objectID"), "write-back must not leak ReferenceTarget JSON\n\(peopleMDText)")
    let peopleEcho = try await movedCoord.ingestMarkdown(at: peopleMDURL)
    if case .skippedUnchangedYAML = peopleEcho {} else { expect(false, "people write-back echo not suppressed: \(peopleEcho)") }

    // P3: Atomic batchApplyMTableEdit + deleteRows (orphan child promotion + retain/trash .md)
    let batchVault = fm.temporaryDirectory.appendingPathComponent("focal-batch-test-\(UUID().uuidString)")
    let batchSidecar = fm.temporaryDirectory.appendingPathComponent("focal-batch-sidecar-\(UUID().uuidString)")
    defer {
        try? fm.removeItem(at: batchVault)
        try? fm.removeItem(at: batchSidecar)
    }
    try fm.createDirectory(at: batchVault.appendingPathComponent("tasks"), withIntermediateDirectories: true)
    let mdKeepName = "focal-p3-keep-\(UUID().uuidString.prefix(8)).md"
    let mdTrashName = "focal-p3-trash-\(UUID().uuidString.prefix(8)).md"
    let mdKeepURL = batchVault.appendingPathComponent("tasks/\(mdKeepName)")
    let mdTrashURL = batchVault.appendingPathComponent("tasks/\(mdTrashName)")
    try """
    ---
    task: Y
    id: bkeep1
    title: 保留文件任务
    status: todo
    priority: p2
    ---
    正文保留
    """.write(to: mdKeepURL, atomically: true, encoding: .utf8)
    try """
    ---
    task: Y
    id: btrsh1
    title: 废纸篓任务
    status: todo
    priority: p2
    ---
    正文将进废纸篓
    """.write(to: mdTrashURL, atomically: true, encoding: .utf8)
    let batchPolicy = SidecarLocationPolicy.forHost(
        appIdentifier: "com.focal.app.batchtest",
        applicationSupportRootURL: batchSidecar.appendingPathComponent("AppSupport"),
        cachesRootURL: batchSidecar.appendingPathComponent("Caches")
    )
    let batchCoord = try await VaultSyncCoordinator.open(vaultRootURL: batchVault, sidecarPolicy: batchPolicy)
    _ = try await batchCoord.ingestMarkdownChanges()
    let lightParentID = try await batchCoord.insertLightweightTodo(title: "轻量父任务")
    let rowsBefore = LegacyPackageReader.snapshotRows(await batchCoord.store.snapshot)
    guard let keepRow = rowsBefore.first(where: { ($0.rawCells[FocalMTableColumns.uid] ?? nil) == "bkeep1" }),
          let trashRow = rowsBefore.first(where: { ($0.rawCells[FocalMTableColumns.uid] ?? nil) == "btrsh1" }) else {
        fatalError("batch test rows missing after ingest")
    }
    let childRowID = try await batchCoord.insertLightweightTodo(
        title: "将提升的子任务",
        extraCells: [FocalMTableColumns.parentID: lightParentID.rawValue]
    )
    let revBeforeBatch = await batchCoord.store.snapshot.token.revision
    let batchReport = try await batchCoord.batchApplyMTableEdit(
        rowIDs: [keepRow.id, trashRow.id, lightParentID],
        updates: [FocalMTableColumns.status: "doing", FocalMTableColumns.priority: "p0"],
        writeBackImmediately: true
    )
    expect(batchReport.updatedRowCount == 3 && batchReport.errors.isEmpty, "batch edit must update 3 rows cleanly")
    expect(batchReport.revision > revBeforeBatch, "batchApplyMTableEdit must advance WAL revision")
    let afterBatchRows = LegacyPackageReader.snapshotRows(await batchCoord.store.snapshot)
    for rid in [keepRow.id, trashRow.id, lightParentID] {
        let row = afterBatchRows.first(where: { $0.id == rid })
        expect((row?.rawCells[FocalMTableColumns.status] ?? nil) == "doing", "batch edit must update status for \(rid.rawValue)")
        expect((row?.rawCells[FocalMTableColumns.priority] ?? nil) == "p0", "batch edit must update priority for \(rid.rawValue)")
    }
    let keepContent = try String(contentsOf: mdKeepURL, encoding: .utf8)
    expect(keepContent.contains("status: doing") && keepContent.contains("priority: p0") && keepContent.contains("正文保留"), "batch writeback must patch YAML frontmatter and preserve body")

    let delRetain = try await batchCoord.deleteRows(
        rowIDs: [keepRow.id, lightParentID],
        promoteChildrenToRoot: true,
        trashLinkedMarkdown: false
    )
    expect(delRetain.deletedRowIDs.count == 2, "deleteRows(retain) must delete 2 rows")
    expect(delRetain.promotedChildRowIDs == [childRowID], "deleteRows must promote unselected child to root")
    expect(delRetain.retainedMarkdownPaths == ["tasks/\(mdKeepName)"], "retain mode must keep .md path")
    expect(fm.fileExists(atPath: mdKeepURL.path), "retain mode must preserve .md file on disk")
    let deletedWM = try await batchCoord.watermarks.record(forRowID: keepRow.id.rawValue)
    expect(deletedWM == nil, "deleteRows must clean watermark")
    let afterRetainRows = LegacyPackageReader.snapshotRows(await batchCoord.store.snapshot)
    let promotedRow = afterRetainRows.first(where: { $0.id == childRowID })
    expect(((promotedRow?.rawCells[FocalMTableColumns.parentID] ?? nil) ?? "").isEmpty, "promoted child parent_id must be empty")

    let delTrash = try await batchCoord.deleteRows(
        rowIDs: [trashRow.id],
        promoteChildrenToRoot: true,
        trashLinkedMarkdown: true
    )
    expect(delTrash.trashedMarkdownPaths == ["tasks/\(mdTrashName)"] && delTrash.errors.isEmpty, "trash mode must trash linked .md")
    expect(!fm.fileExists(atPath: mdTrashURL.path), "trashed .md must no longer exist in vault")
    let trashedCopy = fm.homeDirectoryForCurrentUser.appendingPathComponent(".Trash/\(mdTrashName)")
    if fm.fileExists(atPath: trashedCopy.path) { try? fm.removeItem(at: trashedCopy) }

    print("Bridge CLT verification PASSED (tables=4, views=2, columns=44, roundtrip=OK, people-yaml=OK, path=4-step, migration=idempotent, sync=1000-iter-zero-loop, batch_ops=OK).")
}

final class TestOutcome: @unchecked Sendable {
    var error: Error?
}
let semaphore = DispatchSemaphore(value: 0)
let outcome = TestOutcome()
Task.detached {
    do {
        try await run()
    } catch {
        outcome.error = error
    }
    semaphore.signal()
}
if semaphore.wait(timeout: .now() + 30) == .timedOut {
    fputs("FAIL: bridge test timed out after 30s\n", stderr)
    exit(1)
}
if let error = outcome.error {
    fputs("FAIL: uncaught error: \(error)\n", stderr)
    exit(1)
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
  -o "${WORK_DIR}/bridge_test" \
  "${WORK_DIR}/main.swift" \
  "${BUILD_ROOT}/libFocalVaultBridge.a" \
  "${BUILD_ROOT}/libMTableKernel.a" \
  "${BUILD_ROOT}/libFocalCore.a" \
  -lsqlite3

"${WORK_DIR}/bridge_test" "$REPO_ROOT"
bash "${REPO_ROOT}/tools/verify/test_bridge_schema_migration_clt.sh" && bash "${REPO_ROOT}/tools/verify/test_bridge_contacts_clt.sh"
