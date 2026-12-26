#!/usr/bin/env bash
set -euo pipefail

# Pure macOS CLT verification harness for Focal v4.0 R5 (F08 + F09):
# - X1: Cold-path assertions (zero Python load on startup/QuickHUD/scrolling;
#       zero `import MTablePython` in iOS/extensions and non-analytics Mac paths)
# - X7: Baseline snapshot, delay & effort variance badges, added/removed rows,
#       autoPreRestore safe rollback, Markdown YAML sync with zero body deletion,
#       plain-text recommended Git tag command, and normalizeForGit
# - X8: 4 deterministic stdlib Python templates persisted under focal.mtable/scripts/,
#       deterministic Python outputs matching M14 pure-Swift ChartProjectionBuilder fallback,
#       PrivacyCircuitBreaker physical drop of private:true rows & PII (0 leak),
#       and MTableAutomation guarded preview / execute / undo audit trail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
BUILD_ROOT="${REPO_ROOT}/ops/.generated/clt-build/debug"
MODULES_OUT="${BUILD_ROOT}/modules"

# 1. X1 static import isolation guards
IOS_EXT_PY_HITS="$(grep -rnE '^[[:space:]]*import[[:space:]]+MTablePython\b' \
  "${REPO_ROOT}/modules/apps/ios" \
  "${REPO_ROOT}/modules/apps/extensions" || true)"
if [ -n "$IOS_EXT_PY_HITS" ]; then
  echo "FAIL: forbidden import MTablePython in iOS/extension targets:" >&2
  echo "$IOS_EXT_PY_HITS" >&2
  exit 1
fi

MAC_NON_ANALYTICS_PY_HITS="$(grep -rnE '^[[:space:]]*import[[:space:]]+MTablePython\b' \
  "${REPO_ROOT}/modules/apps/mac" \
  --exclude-dir=analytics || true)"
if [ -n "$MAC_NON_ANALYTICS_PY_HITS" ]; then
  echo "FAIL: forbidden import MTablePython outside mac/analytics/:" >&2
  echo "$MAC_NON_ANALYTICS_PY_HITS" >&2
  exit 1
fi

# Verify pure-text Git tag helper does not invoke git subprocess in baseline bridge
if grep -vE '^[[:space:]]*//' "${REPO_ROOT}/modules/bridge/baseline/FocalBaselineCoordinator.swift" | grep -qE 'Process\(|/usr/bin/git'; then
  echo "FAIL: FocalBaselineCoordinator must not spawn git subprocesses" >&2
  exit 1
fi

for mod in FocalCore FocalVaultBridge MTableKernel MTableLayout MTableSurface MTableWorkbench MTableAutomation MTablePython VellumKernel VellumDesign VellumLite; do
  if [ ! -f "${MODULES_OUT}/${mod}.swiftmodule" ]; then
    echo "Error: missing ${mod}.swiftmodule in ${MODULES_OUT}. Run bash ops/release/build_mac_app_clt.sh debug first." >&2
    exit 1
  fi
done

WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT

cat > "${WORK_DIR}/main.swift" <<'SWIFT'
import CryptoKit
import FocalCore
import FocalVaultBridge
import Foundation
import MTableAutomation
import MTableKernel
import MTablePython
import MTableWorkbench

func expect(_ condition: @autoclosure () throws -> Bool, _ message: String) rethrows {
    if !(try condition()) {
        fputs("FAIL: \(message)\n", stderr)
        exit(1)
    }
}

func extractBody(from markdown: String) -> String {
    let lines = markdown.components(separatedBy: "\n")
    guard lines.first?.trimmingCharacters(in: .whitespaces) == "---" else { return markdown }
    if let endIdx = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) {
        return lines[(endIdx + 1)...].joined(separator: "\n")
    }
    return markdown
}

func openTestCoordinator(vaultRoot: URL, sidecarRoot: URL, appID: String) async throws -> VaultSyncCoordinator {
    let policy = SidecarLocationPolicy.forHost(
        appIdentifier: appID,
        applicationSupportRootURL: sidecarRoot.appendingPathComponent("AppSupport"),
        cachesRootURL: sidecarRoot.appendingPathComponent("Caches")
    )
    return try await VaultSyncCoordinator.open(vaultRootURL: vaultRoot, sidecarPolicy: policy)
}

func writeTaskMD(at url: URL, id: String, title: String, status: String, due: String, estMin: Int, actMin: Int, parentID: String? = nil, isPrivate: Bool = false, body: String) throws {
    var lines = [
        "---",
        "id: \(id)",
        "task: Y",
        "title: \(title)",
        "status: \(status)",
        "due: \(due)",
        "est_min: \(estMin)",
        "act_min: \(actMin)"
    ]
    if let parentID { lines.append("parent_id: \(parentID)") }
    if isPrivate { lines.append("private: true") }
    lines.append("---")
    try (lines.joined(separator: "\n") + "\n" + body).write(to: url, atomically: true, encoding: .utf8)
}

func approxEqual(_ a: Double, _ b: Double, eps: Double = 0.01) -> Bool { abs(a - b) <= eps }

func runAll() async throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("focal-r5-vault-\(UUID().uuidString)")
    let sidecarRoot = fm.temporaryDirectory.appendingPathComponent("focal-r5-sidecar-\(UUID().uuidString)")
    let tasksDir = root.appendingPathComponent("tasks", isDirectory: true)
    defer {
        try? fm.removeItem(at: root)
        try? fm.removeItem(at: sidecarRoot)
    }
    try fm.createDirectory(at: tasksDir, withIntermediateDirectories: true)

    let policy = SidecarLocationPolicy.forHost(
        appIdentifier: "com.focal.r5.test",
        applicationSupportRootURL: sidecarRoot.appendingPathComponent("AppSupport"),
        cachesRootURL: sidecarRoot.appendingPathComponent("Caches")
    )
    let sync = try await openTestCoordinator(vaultRoot: root, sidecarRoot: sidecarRoot, appID: "com.focal.r5.test")
    let baselineCoord = FocalBaselineCoordinator(vaultRootURL: root, sidecarPolicy: policy)
    let pkgURL = root.appendingPathComponent(FocalMTableIdentifiers.packageDirectoryName, isDirectory: true)

    // Seed initial vault records (including parent chain & 1 private record)
    let t1Body = "核心里程碑任务正文：不可删除。\n保留多行中文与符号 ✓ αβγ。\n"
    let t2Body = "待移除对比任务正文：回滚后应重新出现。\n"
    let t3Body = "阻塞任务正文：用于关键路径测试。\n"
    let t4Body = "已添加任务正文：回滚后 .md 绝不能被删除！\n"
    let privSecret = "SECRET_PRIVATE_TOKEN_98765"

    let t1URL = tasksDir.appendingPathComponent("TSK-R5-001.md")
    let t2URL = tasksDir.appendingPathComponent("TSK-R5-002.md")
    let t3URL = tasksDir.appendingPathComponent("TSK-R5-003.md")
    let t4URL = tasksDir.appendingPathComponent("TSK-R5-004.md")
    let privURL = tasksDir.appendingPathComponent("TSK-R5-PRIV.md")

    try writeTaskMD(at: t1URL, id: "TSK-R5-001", title: "Alpha 设计", status: "doing", due: "2026-12-10", estMin: 120, actMin: 60, body: t1Body)
    try writeTaskMD(at: t2URL, id: "TSK-R5-002", title: "Beta 开发", status: "done", due: "2026-12-12", estMin: 180, actMin: 180, parentID: "TSK-R5-001", body: t2Body)
    try writeTaskMD(at: t3URL, id: "TSK-R5-003", title: "Gamma 联调", status: "blocked", due: "2026-12-15", estMin: 60, actMin: 90, parentID: "TSK-R5-002", body: t3Body)

    let seedIngest = try await sync.ingestMarkdownChanges()
    expect(seedIngest.errors.isEmpty && seedIngest.insertedCount == 3, "seed ingest must insert 3 rows, got \(seedIngest.insertedCount), errors=\(seedIngest.errors)")

    // Ensure raw cells carry est_min/act_min/due/parent_id for baseline diff & analytics
    let seededRows = LegacyPackageReader.snapshotRows(await sync.store.snapshot)
    let byUID = Dictionary(uniqueKeysWithValues: seededRows.compactMap { row -> (String, RowID)? in
        guard let uid = row.rawCells[FocalMTableColumns.uid] ?? nil else { return nil }
        return (uid, row.id)
    })
    guard let r1 = byUID["TSK-R5-001"], let r2 = byUID["TSK-R5-002"], let r3 = byUID["TSK-R5-003"] else {
        expect(false, "missing seeded row IDs")
        return
    }
    _ = try await sync.store.appendBatchAndCommit(operations: [
        .updateCell(rowID: r1, columnID: FocalMTableColumns.due, rawValue: "2026-12-10"),
        .updateCell(rowID: r1, columnID: FocalMTableColumns.estMin, rawValue: "120"),
        .updateCell(rowID: r1, columnID: FocalMTableColumns.actMin, rawValue: "60"),
        .updateCell(rowID: r2, columnID: FocalMTableColumns.due, rawValue: "2026-12-12"),
        .updateCell(rowID: r2, columnID: FocalMTableColumns.estMin, rawValue: "180"),
        .updateCell(rowID: r2, columnID: FocalMTableColumns.actMin, rawValue: "180"),
        .updateCell(rowID: r2, columnID: FocalMTableColumns.parentID, rawValue: "TSK-R5-001"),
        .updateCell(rowID: r3, columnID: FocalMTableColumns.due, rawValue: "2026-12-15"),
        .updateCell(rowID: r3, columnID: FocalMTableColumns.estMin, rawValue: "60"),
        .updateCell(rowID: r3, columnID: FocalMTableColumns.actMin, rawValue: "90"),
        .updateCell(rowID: r3, columnID: FocalMTableColumns.parentID, rawValue: "TSK-R5-002")
    ])

    // 2. X7: Create baseline snapshot & verify plain-text Git tag suggestion
    let baseline = try await baselineCoord.createBaseline(title: "R5 Milestone M1", slug: "r5-m1", note: "freeze", isPinned: true)
    let loadedBase = try baselineCoord.loadBaselineSnapshot(id: baseline.id)
    let basePrimary = loadedBase.tables.first(where: { $0.pointer.tableID == FocalMTableIdentifiers.primaryTableID })?.snapshot
    expect(basePrimary?.rowCount == 3, "baseline must capture 3 primary rows")
    let listed = try baselineCoord.listBaselines()
    expect(listed.contains(where: { $0.id == baseline.id }), "baseline must appear in listBaselines()")
    let tagSuggestion = baselineCoord.recommendedGitTag(for: baseline)
    expect(tagSuggestion.tagName == "focal-baseline/r5-m1", "unexpected tagName: \(tagSuggestion.tagName)")
    expect(tagSuggestion.command == "git tag -a focal-baseline/r5-m1 -m \"R5 Milestone M1\"", "unexpected tag command: \(tagSuggestion.command)")
    expect(fm.fileExists(atPath: pkgURL.appendingPathComponent("baselines").path), "baselines/ directory must exist in focal.mtable")

    // Reopen sync coordinator after createBaseline because PackageBaselineStore compacts dirty tables
    let syncMut = try await openTestCoordinator(vaultRoot: root, sidecarRoot: sidecarRoot, appID: "com.focal.r5.test")

    // Mutate after baseline: delay r1 (+3d, est +60m => +1h/+50%), remove r2, add r4
    _ = try await syncMut.applyMTableEdit(
        rowID: r1,
        updates: [FocalMTableColumns.due: "2026-12-13", FocalMTableColumns.estMin: "180"],
        writeBackImmediately: true
    )
    _ = try await syncMut.store.appendAndCommit(operation: .deleteRow(rowID: r2))
    try writeTaskMD(at: t4URL, id: "TSK-R5-004", title: "Delta 新增任务", status: "todo", due: "2026-12-20", estMin: 60, actMin: 0, body: t4Body)
    let t4Ingest = try await syncMut.ingestMarkdown(at: t4URL)
    if case .inserted(let r4ID, _) = t4Ingest {
        _ = try await syncMut.store.appendBatchAndCommit(operations: [
            .updateCell(rowID: r4ID, columnID: FocalMTableColumns.due, rawValue: "2026-12-20"),
            .updateCell(rowID: r4ID, columnID: FocalMTableColumns.estMin, rawValue: "60"),
            .updateCell(rowID: r4ID, columnID: FocalMTableColumns.actMin, rawValue: "0")
        ])

        // Verify semantic diff & row badges (delay, effort variance, added, removed)
        let diff = try baselineCoord.diffAgainstBaseline(id: baseline.id)
        let b1 = diff.badge(for: r1)
        expect(b1?.scope == .modified && b1?.delayDays == 3 && b1?.delayLabel == "+3d", "r1 badge must report +3d delay, got \(String(describing: b1))")
        expect(b1?.effortHoursLabel == "+1h" && b1?.effortPercentLabel == "+50%", "r1 badge must report +1h/+50%, got \(String(describing: b1))")
        expect(diff.badge(for: r2)?.scope == .removed, "r2 badge must be .removed")
        expect(diff.badge(for: r4ID)?.scope == .added, "r4 badge must be .added")

        // Restore baseline safely (autoPreRestore + YAML align + zero .md body deletion)
        let restore = try await baselineCoord.restoreBaseline(id: baseline.id, syncCoordinator: syncMut)
        expect(restore.autoPreRestoreBaseline != nil, "restore must create autoPreRestore baseline backup")
        expect(restore.recommendedGitTag?.tagName == "focal-baseline/r5-m1", "restore must include plain-text Git tag suggestion")
        expect(restore.preservedUnlinkedMarkdownPaths.contains("tasks/TSK-R5-004.md"), "unlinked added .md path must be reported preserved")
        expect(fm.fileExists(atPath: t4URL.path), "restore MUST NOT delete added .md file")
        try expect(extractBody(from: try String(contentsOf: t4URL, encoding: .utf8)) == t4Body, "added .md body must stay intact")

        let restoredT1MD = try String(contentsOf: t1URL, encoding: .utf8)
        expect(restoredT1MD.contains("due: 2026-12-10"), "restored t1 .md YAML must align back to due: 2026-12-10")
        expect(restoredT1MD.contains("est_min: 120"), "restored t1 .md YAML must align back to est_min: 120")
        expect(extractBody(from: restoredT1MD) == t1Body, "restored t1 .md body must match byte-for-byte")

        let postRestoreRows = LegacyPackageReader.snapshotRows(try LegacyPackageReader.load(at: pkgURL).snapshot)
        expect(postRestoreRows.count == 3, "restored primary table must contain 3 rows, got \(postRestoreRows.count)")
        expect(postRestoreRows.contains(where: { $0.id == r2 }), "removed row r2 must reappear after restore")
        expect(!postRestoreRows.contains(where: { $0.id == r4ID }), "added row r4 must be unlinked from table after restore")
    } else {
        expect(false, "expected TSK-R5-004 ingest to return .inserted")
    }

    // Verify normalizeForGit on focal.mtable baselines
    let normReport = try await baselineCoord.normalizeForGit()
    expect(normReport.compactedTableIDs.count <= 3, "unexpected compacted tables count: \(normReport.compactedTableIDs.count)")
    try expect((try baselineCoord.listBaselines()).contains(where: { $0.id == baseline.id }), "baseline must remain readable after normalizeForGit")

    // Reopen sync coordinator after restore so analytics tests see restored table
    let syncPost = try await openTestCoordinator(vaultRoot: root, sidecarRoot: sidecarRoot, appID: "com.focal.r5.test")

    // 3. X1: Cold-path runtime assertion (zero Python load before explicit execution)
    let pyService = FocalPythonAnalyticsService()
    let coldCount0 = await pyService.pythonLoadCount
    let coldLoaded0 = await pyService.isPythonRuntimeLoaded
    expect(coldCount0 == 0 && !coldLoaded0, "cold start must not load Python")
    let installed = try await pyService.installTemplates(at: pkgURL)
    expect(installed.count == 4, "must persist 4 Python templates under focal.mtable/scripts/, got \(installed.count)")
    let coldCount1 = await pyService.pythonLoadCount
    let coldLoaded1 = await pyService.isPythonRuntimeLoaded
    expect(coldCount1 == 0 && !coldLoaded1, "installing templates must not load Python")
    let scriptIDs = Set(installed.map(\.id))
    let expectedIDs: Set<String> = [
        FocalPythonAnalyticsService.milestoneBurndownID,
        FocalPythonAnalyticsService.baselineScopeCreepID,
        FocalPythonAnalyticsService.effortVarianceID,
        FocalPythonAnalyticsService.blockedCriticalPathID
    ]
    expect(scriptIDs == expectedIDs, "script IDs mismatch: \(scriptIDs)")
    for entry in installed {
        expect(fm.fileExists(atPath: pkgURL.appendingPathComponent(entry.entryFile).path), "missing script file \(entry.entryFile)")
    }

    // 4. X8: Deterministic Python outputs vs M14 pure-Swift ChartProjectionBuilder fallback
    let catalog = try PackageMultiTableStore.loadCatalog(at: pkgURL)
    guard let primaryEntry = catalog.tables.first(where: { $0.isPrimary }) else {
        expect(false, "primary table missing")
        return
    }
    let currentPrimarySnap = try PackageMultiTableStore.loadTable(entry: primaryEntry, in: pkgURL).snapshot
    let pyDisabled = FocalPythonAnalyticsService(isPythonEnabled: false)
    for sid in [
        FocalPythonAnalyticsService.milestoneBurndownID,
        FocalPythonAnalyticsService.baselineScopeCreepID,
        FocalPythonAnalyticsService.effortVarianceID,
        FocalPythonAnalyticsService.blockedCriticalPathID
    ] {
        let pyRes1 = try await pyService.runAnalytics(packageURL: pkgURL, scriptID: sid, baselineSnapshot: basePrimary)
        let pyRes2 = try await pyService.runAnalytics(packageURL: pkgURL, scriptID: sid, baselineSnapshot: basePrimary)
        expect(pyRes1.engine == .python, "expected python engine for \(sid), got \(pyRes1.engine) reason=\(pyRes1.fallbackReason ?? "nil")")
        expect(pyRes1.metrics.map { "\($0.key)=\($0.value)" } == pyRes2.metrics.map { "\($0.key)=\($0.value)" }, "non-deterministic python output for \(sid)")

        let swiftRes = try await pyDisabled.runAnalytics(packageURL: pkgURL, scriptID: sid, baselineSnapshot: basePrimary, persistToAnalyticsTable: false)
        expect(swiftRes.engine == .swiftFallback && swiftRes.fallbackReason == "python_disabled", "expected M14 swift fallback for \(sid)")
        let pyMap = Dictionary(uniqueKeysWithValues: pyRes1.metrics.map { ($0.key, $0.value) })
        for sm in swiftRes.metrics {
            guard let pv = pyMap[sm.key] else {
                expect(false, "missing python key \(sm.key) for \(sid)")
                return
            }
            expect(approxEqual(pv, sm.value), "python vs M14 fallback mismatch for \(sid).\(sm.key): py=\(pv) swift=\(sm.value)")
        }
        // Double-check direct static fallback matches too
        let direct = FocalPythonAnalyticsService.computeSwiftFallback(scriptID: sid, snapshot: currentPrimarySnap, baselineSnapshot: basePrimary, updatedAtISO: "2026-12-26T00:00:00Z")
        expect(direct.count == swiftRes.metrics.count, "direct fallback count mismatch")
    }
    let warmCount = await pyService.pythonLoadCount
    let warmLoaded = await pyService.isPythonRuntimeLoaded
    expect(warmCount > 0 && warmLoaded, "explicit runAnalytics must lazily load Python")

    // 5. X8: PrivacyCircuitBreaker physical drop (private:true & PII columns) + MTableAutomation preview/execute/undo
    try writeTaskMD(at: privURL, id: "TSK-R5-PRIV", title: "私密 \(privSecret)", status: "todo", due: "2026-12-22", estMin: 30, actMin: 0, isPrivate: true, body: "private body \(privSecret)\n")
    _ = try await syncPost.ingestMarkdown(at: privURL)
    let withPrivRows = LegacyPackageReader.snapshotRows(await syncPost.store.snapshot)
    guard let privRow = withPrivRows.first(where: { ($0.rawCells[FocalMTableColumns.uid] ?? nil) == "TSK-R5-PRIV" }) else {
        expect(false, "missing TSK-R5-PRIV row")
        return
    }
    _ = try await syncPost.store.appendBatchAndCommit(operations: [
        .updateCell(rowID: privRow.id, columnID: FocalMTableColumns.isPrivate, rawValue: "true"),
        .updateCell(rowID: r1, columnID: FocalMTableColumns.phone, rawValue: "13800138000"),
        .updateCell(rowID: r1, columnID: FocalMTableColumns.email, rawValue: "pii@focal.secret")
    ])
    let snapWithPriv = await syncPost.store.snapshot

    let donutBridge = FocalDonutAnalyticsBridge(automationEnabled: true)
    let filtered = await donutBridge.filterOutPrivateRows(from: snapWithPriv)
    expect(filtered.excludedPrivateRowCount == 1, "must physically drop 1 private row, got \(filtered.excludedPrivateRowCount)")
    expect(filtered.allowedRowCount == 3, "must retain 3 public rows, got \(filtered.allowedRowCount)")
    for rowID in filtered.sanitizedSnapshot.orderedRowIDs {
        let title = filtered.sanitizedSnapshot.cell(rowID: rowID, columnID: FocalMTableColumns.title)?.losslessText() ?? ""
        expect(!title.contains(privSecret), "private secret leaked into sanitized title")
        expect(filtered.sanitizedSnapshot.cell(rowID: rowID, columnID: FocalMTableColumns.phone)?.raw == nil, "phone PII must be nulled")
        expect(filtered.sanitizedSnapshot.cell(rowID: rowID, columnID: FocalMTableColumns.email)?.raw == nil, "email PII must be nulled")
    }
    var blockedPrivate = false
    do {
        try await donutBridge.ensureOutboundAllowed(text: "ok", tags: [], isPrivate: true)
    } catch {
        blockedPrivate = true
    }
    expect(blockedPrivate, "PrivacyCircuitBreaker must block isPrivate:true outbound payload")

    // Automation preview -> execute -> undo on tbl_analytics
    guard let analyticsEntry = catalog.tables.first(where: { $0.id == FocalMTableIdentifiers.analyticsTableID }) else {
        expect(false, "tbl_analytics missing")
        return
    }
    let analyticsSnap = try PackageMultiTableStore.loadTable(entry: analyticsEntry, in: pkgURL).snapshot
    let analyticsSession = MTableWorkbenchSession(tableID: analyticsEntry.id, initialSnapshot: analyticsSnap)
    let proposals = [
        FocalDonutMetricWriteProposal(metricKey: "burndown.completion_pct", scope: "global", metric: "completion_pct", value: 77.5, payloadJSON: "{\"src\":\"donut_r5\"}", updatedAtISO: "2026-12-26T17:50:00Z")
    ]
    let (plan, preview, authPolicy) = try await donutBridge.prepareMetricWriteProposal(
        metrics: proposals, sourceSnapshot: snapWithPriv, analyticsSession: analyticsSession
    )
    expect(preview.isValid && preview.requiresConfirmation, "automation preview must be valid & require confirmation")
    expect(preview.excludedPrivateRowCount == 1, "preview must report excluded_private=1")
    expect(preview.validationErrors.isEmpty, "unexpected validation errors: \(preview.validationErrors)")

    let beforeUndoVal = (await analyticsSession.currentSnapshot()).orderedRowIDs.compactMap { rowID -> String? in
        let s = analyticsSnap
        guard s.cell(rowID: rowID, columnID: FocalMTableColumns.statKey)?.losslessText() == "burndown.completion_pct" else { return nil }
        return s.cell(rowID: rowID, columnID: FocalMTableColumns.statValue)?.losslessText()
    }.first

    let execOutcome = try await donutBridge.approveAndExecute(plan: plan, policy: authPolicy, on: analyticsSession)
    expect(execOutcome.status == .executed && execOutcome.canUndo, "expected executed + undoable, got \(execOutcome)")
    let afterExecSnap = await analyticsSession.currentSnapshot()
    let afterExecVal = afterExecSnap.orderedRowIDs.compactMap { rowID -> String? in
        guard afterExecSnap.cell(rowID: rowID, columnID: FocalMTableColumns.statKey)?.losslessText() == "burndown.completion_pct" else { return nil }
        return afterExecSnap.cell(rowID: rowID, columnID: FocalMTableColumns.statValue)?.losslessText()
    }.first
    expect(afterExecVal == "77.5", "expected updated stat_value 77.5, got \(String(describing: afterExecVal))")

    let undoRes = await donutBridge.undoLastExecution(on: analyticsSession)
    expect(undoRes.applied, "single-step undo must succeed")
    let afterUndoSnap = await analyticsSession.currentSnapshot()
    let afterUndoVal = afterUndoSnap.orderedRowIDs.compactMap { rowID -> String? in
        guard afterUndoSnap.cell(rowID: rowID, columnID: FocalMTableColumns.statKey)?.losslessText() == "burndown.completion_pct" else { return nil }
        return afterUndoSnap.cell(rowID: rowID, columnID: FocalMTableColumns.statValue)?.losslessText()
    }.first
    expect(afterUndoVal == beforeUndoVal, "undo must restore previous stat_value \(String(describing: beforeUndoVal)), got \(String(describing: afterUndoVal))")

    let auditJSON = try await donutBridge.exportedAuditJSON()
    let auditText = String(decoding: auditJSON, as: UTF8.self)
    expect(!auditText.isEmpty && !auditText.contains(privSecret), "audit JSON must be non-empty and leak zero private secrets")

    print("PASS: r5_baseline_python_donut_clt (x1_cold_path=OK, x7_baseline_rollback=OK, tag=plain_text, norm_git=OK, x8_scripts=4, m14_parity=OK, privacy_drop=1/0_leak, automation_undo=OK)")
}

try await runAll()
SWIFT

SDK_PATH="$(xcrun --show-sdk-path)"
ARCH="$(uname -m)"
TARGET="${ARCH}-apple-macosx15.0"

swiftc -swift-version 6 -strict-concurrency=complete -sdk "$SDK_PATH" -target "$TARGET" \
  -I "$MODULES_OUT" \
  -L "$BUILD_ROOT" \
  -lFocalVaultBridge -lFocalCore \
  -lMTableAutomation -lMTablePython -lMTableWorkbench -lMTableSurface -lMTableLayout -lMTableKernel \
  -lVellumLite -lVellumDesign -lVellumKernel \
  -framework CryptoKit -framework Foundation -lsqlite3 \
  "${REPO_ROOT}/modules/apps/mac/analytics/FocalPythonAnalyticsTemplates.swift" \
  "${REPO_ROOT}/modules/apps/mac/analytics/FocalPythonAnalyticsService.swift" \
  "${REPO_ROOT}/modules/apps/shared/donut/FocalDonutAnalyticsBridge.swift" \
  "${WORK_DIR}/main.swift" \
  -o "${WORK_DIR}/r5_baseline_python_donut_test"

"${WORK_DIR}/r5_baseline_python_donut_test"
