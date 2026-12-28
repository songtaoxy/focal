#!/usr/bin/env bash
set -euo pipefail

# Pure macOS CLT verification harness for Focal v4.0 R4 (F07):
# - Static zero `import AppKit` check under modules/apps/ios/ and modules/apps/extensions/
# - FocalRecordFormProfile lightList / projectEng column filtering & form helpers
# - Entity action chips & FocalRecordFormEntityActionHelper resolution
# - X6: simulated iCloud dual-file non-atomic out-of-order arrival & dual-device
#       offline concurrent edits (iOS status edit + Mac Markdown body edit)
# - .icloud placeholder non-deletion safety & post-download flush convergence
# - Share Extension atomic .md drop ingested cleanly by MDToMTableIngestor
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
BUILD_ROOT="${REPO_ROOT}/ops/.generated/clt-build/debug"
MODULES_OUT="${BUILD_ROOT}/modules"

# 1. Static AppKit isolation guard for iOS app and extensions
APPKIT_HITS="$(grep -rnE '^[[:space:]]*import[[:space:]]+AppKit\b' \
  "${REPO_ROOT}/modules/apps/ios" \
  "${REPO_ROOT}/modules/apps/extensions" || true)"
if [ -n "$APPKIT_HITS" ]; then
  echo "FAIL: forbidden import AppKit detected in iOS/extension targets:" >&2
  echo "$APPKIT_HITS" >&2
  exit 1
fi

for mod in FocalCore FocalVaultBridge MTableKernel MTableFormUI VellumKernel VellumLite; do
  if [ ! -f "${MODULES_OUT}/${mod}.swiftmodule" ]; then
    echo "Error: missing ${mod}.swiftmodule in ${MODULES_OUT}. Run bash ops/release/build_mac_app_clt.sh debug first." >&2
    exit 1
  fi
done

WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT

cat > "${WORK_DIR}/main.swift" <<'SWIFT'
import Foundation
import FocalCore
import FocalVaultBridge
import MTableFormUI
import MTableKernel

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

func runAll() async throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("focal-r4-x6-vault-\(UUID().uuidString)")
    let sidecarRoot = fm.temporaryDirectory.appendingPathComponent("focal-r4-x6-sidecar-\(UUID().uuidString)")
    let tasksDir = root.appendingPathComponent("tasks", isDirectory: true)
    defer {
        try? fm.removeItem(at: root)
        try? fm.removeItem(at: sidecarRoot)
    }
    try fm.createDirectory(at: tasksDir, withIntermediateDirectories: true)

    // 2. FocalRecordFormProfile lightList vs projectEng column filtering & form helpers
    let lightIDs = FocalRecordFormProfile.lightList.visibleColumnIDs
    let engIDs = FocalRecordFormProfile.projectEng.visibleColumnIDs
    expect(FocalRecordFormProfile.lightList.viewID == FocalMTableIdentifiers.lightListViewID, "lightList viewID mismatch")
    expect(FocalRecordFormProfile.projectEng.viewID == FocalMTableIdentifiers.projectEngineeringViewID, "projectEng viewID mismatch")
    expect(!lightIDs.isEmpty && lightIDs.count < engIDs.count, "lightList must expose strictly fewer columns than projectEng")
    expect(lightIDs == FocalMTableColumns.lightListOrder, "lightList column order mismatch")
    expect(engIDs == FocalMTableColumns.projectEngineeringOrder, "projectEng column order mismatch")
    expect(Set(lightIDs).isSubset(of: Set(engIDs)), "lightList columns must be a subset of projectEng")
    expect(FocalRecordFormProfile.lightList.visibleColumns.count == lightIDs.count, "lightList schema lookup must resolve all columns")
    expect(FocalRecordFormProfile.projectEng.visibleColumns.count == engIDs.count, "projectEng schema lookup must resolve all columns")
    expect(FocalRecordFormStatusOption.allCases.count == 5, "task lifecycle must expose 5 states")
    expect(FocalRecordFormStatusOption.resolve("doing") == .doing, "status resolve failed for doing")
    expect(FocalRecordFormStatusOption.resolve("unexpected") == .todo, "unknown status must default to todo")

    let initialMD = FocalRecordFormYAMLBuilder.makeInitialMarkdown(
        rowID: RowID("TSK-LAZY-01"),
        rawCells: [FocalMTableColumns.uid: "TSK-LAZY-01", FocalMTableColumns.title: "懒创建: 测试", FocalMTableColumns.status: "doing"]
    )
    expect(initialMD.hasPrefix("---\n") && initialMD.contains("id: TSK-LAZY-01") && initialMD.contains("task: Y"), "generated YAML missing required keys")

    // 3. Entity action chips & cross-platform resolution
    let schemaByID = Dictionary(uniqueKeysWithValues: FocalMTableSchemaBootstrap.tasksSchema.columns.map { ($0.id, $0) })
    let phoneCol = schemaByID[FocalMTableColumns.phone]!
    let emailCol = schemaByID[FocalMTableColumns.email]!
    let geoCol = schemaByID[FocalMTableColumns.geo]!
    let artifactCol = schemaByID[FocalMTableColumns.artifactPath]!

    let phoneChips = MTableFormEntityActionRouter.chips(for: phoneCol, valueText: "+86 13800138000")
    expect(phoneChips.contains(where: { if case .callPhone = $0.action { return true }; return false }), "phone chips must include call action")
    if let callChip = phoneChips.first(where: { if case .callPhone = $0.action { return true }; return false }) {
        let resolved = FocalRecordFormEntityActionHelper.resolve(callChip.action, recordID: "TSK-1", vaultRootURL: root)
        if case .openURL(let url) = resolved {
            expect(url.scheme == "tel", "call action must resolve to tel:// URL")
        } else {
            expect(false, "call action must resolve to .openURL")
        }
    }

    let emailChips = MTableFormEntityActionRouter.chips(for: emailCol, valueText: "dev@focal.app")
    if let mailChip = emailChips.first(where: { if case .composeEmail = $0.action { return true }; return false }) {
        let resolved = FocalRecordFormEntityActionHelper.resolve(mailChip.action, recordID: "TSK-1", vaultRootURL: root)
        if case .openURL(let url) = resolved {
            expect(url.scheme == "mailto", "email action must resolve to mailto: URL")
        } else {
            expect(false, "email action must resolve to .openURL")
        }
    } else {
        expect(false, "email chips must include composeEmail action")
    }

    let geoChips = MTableFormEntityActionRouter.chips(for: geoCol, valueText: "31.2304,121.4737")
    expect(!geoChips.isEmpty, "geo chips must not be empty for valid coordinates")
    if let geoChip = geoChips.first(where: { if case .openGeoLocation = $0.action { return true }; return false }) {
        let resolved = FocalRecordFormEntityActionHelper.resolve(geoChip.action, recordID: "TSK-1", vaultRootURL: root)
        if case .openURL = resolved {
            // ok
        } else {
            expect(false, "geo action must resolve to .openURL")
        }
    } else {
        expect(false, "geo chips must include openGeoLocation action")
    }

    let sampleArtifact = tasksDir.appendingPathComponent("spec.md")
    try "artifact body\n".write(to: sampleArtifact, atomically: true, encoding: .utf8)
    let okFileAction = FocalRecordFormEntityActionHelper.resolve(
        .openFilePath(MTableFilePathValue(path: "tasks/spec.md", kind: .file)),
        recordID: "TSK-1",
        vaultRootURL: root
    )
    expect(okFileAction == .openFile(sampleArtifact.standardizedFileURL), "existing artifact must resolve to .openFile")
    let okRevealAction = FocalRecordFormEntityActionHelper.resolve(
        .revealFilePath(MTableFilePathValue(path: "tasks/spec.md", kind: .file)),
        recordID: "TSK-1",
        vaultRootURL: root
    )
    expect(okRevealAction == .revealFile(sampleArtifact.standardizedFileURL), "existing artifact must resolve to .revealFile")
    let escapedAction = FocalRecordFormEntityActionHelper.resolve(
        .openFilePath(MTableFilePathValue(path: "../outside.md", kind: .file)),
        recordID: "TSK-1",
        vaultRootURL: root
    )
    if case .unavailable = escapedAction {} else { expect(false, "path escape must be rejected") }
    let escapedRevealAction = FocalRecordFormEntityActionHelper.resolve(
        .revealFilePath(MTableFilePathValue(path: "../outside.md", kind: .file)),
        recordID: "TSK-1",
        vaultRootURL: root
    )
    if case .unavailable = escapedRevealAction {} else { expect(false, "reveal path escape must be rejected") }
    let artifactChips = MTableFormEntityActionRouter.chips(for: artifactCol, valueText: "tasks/spec.md")
    expect(!artifactChips.isEmpty, "artifactPath chips must not be empty")
    expect(artifactChips.contains(where: { if case .revealFilePath = $0.action { return true }; return false }), "artifactPath chips must include revealFilePath action")

    // 4. X6: non-atomic out-of-order iCloud arrival + dual-device offline concurrent edit
    let coord = try await openTestCoordinator(vaultRoot: root, sidecarRoot: sidecarRoot, appID: "com.focal.app.r4x6")
    let x6URL = tasksDir.appendingPathComponent("TSK-X6-001.md")
    let initialX6 = """
    ---
    id: TSK-X6-001
    task: Y
    title: X6并发测试
    status: todo
    progress: 0
    ---
    Mac 初始正文
    """
    try initialX6.write(to: x6URL, atomically: true, encoding: .utf8)
    let ingestInitial = try await coord.ingestMarkdown(at: x6URL)
    if case .inserted = ingestInitial {} else { expect(false, "initial X6 ingest must insert row") }

    // 4a. Non-atomic arrival: iOS edits structured state offline (dirty_to_md=1) BEFORE Mac .md arrives
    let rowsBefore = LegacyPackageReader.snapshotRows(await coord.store.snapshot)
    guard let x6Row = rowsBefore.first(where: { ($0.rawCells[FocalMTableColumns.uid] ?? nil) == "TSK-X6-001" }) else {
        expect(false, "missing TSK-X6-001 row after initial ingest")
        return
    }
    let deferRes = try await coord.applyMTableEdit(
        rowID: x6Row.id,
        updates: [FocalMTableColumns.status: "doing", FocalMTableColumns.progress: "50"],
        writeBackImmediately: false
    )
    if case .deferredMissingFile = deferRes {} else {
        expect(false, "offline edit with deferred writeback must park dirty_to_md")
    }
    let dirtyAfterX6Edit = try await coord.watermarks.dirtyRecords()
    expect(dirtyAfterX6Edit.contains(where: { $0.rowID == x6Row.id.rawValue }), "X6 row must be parked dirty_to_md=1")

    // 4b. Mac concurrently modifies Markdown body + adds custom YAML key while carrying stale status: todo
    let macEditedBody = "Mac 离线新增正文段落\n保留中文与符号：✓ αβγ\n"
    let macConcurrentMD = """
    ---
    id: TSK-X6-001
    task: Y
    title: X6并发测试
    status: todo
    progress: 0
    mac_note: keep_me
    ---
    """ + "\n" + macEditedBody
    try macConcurrentMD.write(to: x6URL, atomically: true, encoding: .utf8)

    // 4c. Out-of-order new Mac file arrives before table sync snapshot (must insert, never delete existing row)
    let earlyURL = tasksDir.appendingPathComponent("TSK-X6-EARLY.md")
    let earlyMD = """
    ---
    id: TSK-X6-EARLY
    task: Y
    title: 乱序先到文件
    status: todo
    ---
    early arrival body
    """
    try earlyMD.write(to: earlyURL, atomically: true, encoding: .utf8)
    let earlyIngest = try await coord.ingestMarkdown(at: earlyURL)
    if case .inserted = earlyIngest {} else { expect(false, "early out-of-order .md must insert cleanly") }

    // 4d. Late Mac concurrent .md for TSK-X6-001 arrives -> table wins on structured conflict, no overwrite/delete
    let conflictIngest = try await coord.ingestMarkdown(at: x6URL)
    if case .skippedConflictTableWins = conflictIngest {} else {
        expect(false, "concurrent Mac .md with dirty_to_md=1 must yield .skippedConflictTableWins")
    }
    let rowsAfterConflict = LegacyPackageReader.snapshotRows(await coord.store.snapshot)
    let x6AfterConflict = rowsAfterConflict.first(where: { $0.id == x6Row.id })
    expect((x6AfterConflict?.rawCells[FocalMTableColumns.status] ?? nil) == "doing", "iOS status=doing must survive conflict")
    expect((x6AfterConflict?.rawCells[FocalMTableColumns.progress] ?? nil) == "50", "iOS progress=50 must survive conflict")
    expect(rowsAfterConflict.contains(where: { ($0.rawCells[FocalMTableColumns.uid] ?? nil) == "TSK-X6-EARLY" }), "early row must not be deleted")

    // 4e. Flush pending writes -> converge YAML to iOS state while preserving Mac body & custom key 100%
    let flushResults = try await coord.flushPendingToMarkdown()
    expect(flushResults.contains(where: { if case .written = $0 { return true }; return false }), "flushPendingToMarkdown must write back X6 row")
    let convergedMD = try String(contentsOf: x6URL, encoding: .utf8)
    expect(convergedMD.contains("status: doing"), "converged .md must reflect iOS status: doing")
    expect(convergedMD.contains("progress: 50"), "converged .md must reflect iOS progress: 50")
    expect(convergedMD.contains("mac_note: keep_me"), "converged .md must preserve Mac custom YAML key")
    expect(extractBody(from: convergedMD) == macEditedBody, "converged .md body must match Mac offline edit byte-for-byte")

    // Re-ingest after convergence must short-circuit with zero echo loop
    let echoCheck = try await coord.ingestMarkdown(at: x6URL)
    if case .skippedUnchangedYAML = echoCheck {} else {
        expect(false, "post-convergence re-ingest must short-circuit with .skippedUnchangedYAML")
    }

    // 5. .icloud placeholder safety & post-download flush
    let icloudExpected = tasksDir.appendingPathComponent("TSK-ICLOUD-001.md")
    let icloudPlaceholder = tasksDir.appendingPathComponent(".TSK-ICLOUD-001.md.icloud")
    try "bplist-placeholder".write(to: icloudPlaceholder, atomically: true, encoding: .utf8)
    var downloadRequestedURL: URL?
    let icloudResolve = FocalPathResolver.resolve(
        "tasks/TSK-ICLOUD-001.md",
        recordID: "TSK-ICLOUD-001",
        vaultRootURL: root,
        triggerICloudDownload: true,
        iCloudDownloadHandler: { downloadRequestedURL = $0 }
    )
    expect(icloudResolve.isICloudDownloading, "missing real .md with .icloud sibling must resolve as .icloudDownloading")
    expect(downloadRequestedURL == icloudPlaceholder.standardizedFileURL, "iCloud download trigger must target placeholder URL")
    let formSourceState = FocalRecordFormSourceState.from(icloudResolve)
    expect(formSourceState.isICloudDownloading && !formSourceState.canEditBody, "form source state must show downloading and block body edit")

    let icloudRowID = RowID("TSK-ICLOUD-001")
    _ = try await coord.store.appendAndCommit(
        operation: .insertRow(
            rowID: icloudRowID,
            rawCells: [
                FocalMTableColumns.uid: "TSK-ICLOUD-001",
                FocalMTableColumns.kind: "task",
                FocalMTableColumns.title: "云端占位任务",
                FocalMTableColumns.status: "todo",
                FocalMTableColumns.sourceMD: "tasks/TSK-ICLOUD-001.md"
            ],
            atIndex: nil
        )
    )
    let deferredICloud = try await coord.applyMTableEdit(
        rowID: icloudRowID,
        updates: [FocalMTableColumns.status: "done", FocalMTableColumns.progress: "100"],
        writeBackImmediately: true
    )
    if case .deferredICloudPlaceholder = deferredICloud {} else {
        expect(false, "write against .icloud placeholder must return .deferredICloudPlaceholder")
    }
    expect(fm.fileExists(atPath: icloudPlaceholder.path), ".icloud placeholder must NOT be deleted")
    expect(!fm.fileExists(atPath: icloudExpected.path), "must NOT materialize empty .md over .icloud placeholder")
    let dirtyAfterICloud = try await coord.watermarks.dirtyRecords()
    expect(dirtyAfterICloud.contains(where: { $0.rowID == icloudRowID.rawValue }), "iCloud row must remain dirty_to_md=1")

    // Simulate download completion: materialize real .md and remove placeholder, then flush
    let downloadedBody = "云端下载完成的完整正文。\n"
    let downloadedMD = """
    ---
    id: TSK-ICLOUD-001
    task: Y
    title: 云端占位任务
    status: todo
    progress: 0
    ---
    """ + "\n" + downloadedBody
    try downloadedMD.write(to: icloudExpected, atomically: true, encoding: .utf8)
    try fm.removeItem(at: icloudPlaceholder)
    let postDownloadFlush = try await coord.flushPendingToMarkdown()
    expect(postDownloadFlush.contains(where: { if case .written(let id, _, _) = $0 { return id == icloudRowID }; return false }), "post-download flush must write back status: done")
    let updatedICloudMD = try String(contentsOf: icloudExpected, encoding: .utf8)
    expect(updatedICloudMD.contains("status: done"), "post-download .md must converge to status: done")
    expect(extractBody(from: updatedICloudMD) == downloadedBody, "post-download .md body must remain untouched")
    let dirtyAfterFlush = try await coord.watermarks.dirtyRecords()
    expect(dirtyAfterFlush.isEmpty, "dirty_to_md queue must be empty after flush")

    // 6. Share Extension atomic .md drop ingested cleanly by MDToMTableIngestor
    let clipDropURL = tasksDir.appendingPathComponent("clip-atomic-001.md")
    let clipDropMD = """
    ---
    id: CLP-SHARE-001
    clip: Y
    title: Share扩展剪藏
    status: todo
    source_type: ios
    ---
    Atomic clip body dropped under <120MB fallback.
    """
    let promotedDropURL = tasksDir.appendingPathComponent("task-atomic-002.md")
    let promotedDropMD = """
    ---
    id: TSK-SHARE-002
    task: Y
    clip: Y
    title: Share扩展转待办
    status: todo
    source_type: ios
    ---
    Atomic promoted task dropped to tasks/.
    """
    try Data(clipDropMD.utf8).write(to: clipDropURL, options: .atomic)
    try Data(promotedDropMD.utf8).write(to: promotedDropURL, options: .atomic)

    let shareReport = try await coord.ingestMarkdownChanges()
    expect(shareReport.errors.isEmpty, "share drop ingest must report zero errors: \(shareReport.errors)")
    expect(shareReport.insertedCount == 2, "expected 2 inserted rows from Share Extension drops, got \(shareReport.insertedCount)")
    let finalRows = LegacyPackageReader.snapshotRows(await coord.store.snapshot)
    expect(finalRows.contains(where: { ($0.rawCells[FocalMTableColumns.uid] ?? nil) == "CLP-SHARE-001" }), "CLP-SHARE-001 must be ingested")
    expect(finalRows.contains(where: { ($0.rawCells[FocalMTableColumns.uid] ?? nil) == "TSK-SHARE-002" }), "TSK-SHARE-002 must be ingested")

    let secondScan = try await coord.ingestMarkdownChanges()
    expect(secondScan.insertedCount == 0 && secondScan.updatedCount == 0, "second ingest scan must be idempotent")

    print("PASS: r4_form_ios_clt (zero_appkit=OK, profiles=2, chips=OK, x6_converge=OK, icloud_flush=OK, share_drop=2)")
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
  -lMTableFormUI -lMTableKernel \
  -lVellumLite -lVellumDesign -lVellumKernel \
  -framework SwiftUI -framework CryptoKit -framework Foundation -lsqlite3 \
  "${REPO_ROOT}/modules/apps/shared/record-form/FocalRecordFormProfile.swift" \
  "${WORK_DIR}/main.swift" \
  -o "${WORK_DIR}/r4_form_ios_test"

"${WORK_DIR}/r4_form_ios_test"
