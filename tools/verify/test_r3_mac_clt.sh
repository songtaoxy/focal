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
import FocalVaultBridge
import MTableKernel
import MTableMacWorkbench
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

    print("PASS: r3_mac_clt (zero_md=OK, presets=2, lazy_md=OK, yaml_lossless_bom=OK, fallback=OK, bookmarks=2)")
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

swiftc -swift-version 6 -strict-concurrency=complete -sdk "$SDK_PATH" -target "$TARGET" \
  -I "$MODULES_OUT" \
  -L "$BUILD_ROOT" \
  -lFocalVaultBridge -lFocalCore \
  -lMTableMacWorkbench -lMTableWorkbench -lMTableSurface -lMTableLayout -lMTableKernel \
  -lVellumLite -lVellumDesign -lVellumKernel \
  -framework AppKit -framework SwiftUI -framework CryptoKit -framework Foundation -lsqlite3 \
  "${REPO_ROOT}/modules/apps/mac/mtable-workspace/FocalMacMTableModels.swift" \
  "${REPO_ROOT}/modules/apps/mac/mtable-workspace/FocalMacMTableProjectionBuilder.swift" \
  "${REPO_ROOT}/modules/apps/mac/source-editor/ExternalEditorLauncher.swift" \
  "${REPO_ROOT}/modules/apps/mac/source-editor/FocalSourceDrawerView.swift" \
  "${REPO_ROOT}/modules/apps/mac/source-editor/FocalEntityPopoverBridge.swift" \
  "${WORK_DIR}/main.swift" \
  -o "${WORK_DIR}/r3_mac_test"

"${WORK_DIR}/r3_mac_test"
