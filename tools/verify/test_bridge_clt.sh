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

func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() {
        fputs("FAIL: \(message)\n", stderr)
        exit(1)
    }
}

func run() throws {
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
    expect(tableIDs == Set(["primary", "tbl_projects", "tbl_analytics"]), "unexpected tables: \(tableIDs)")

    let primaryLoaded = try LegacyPackageReader.load(at: first.packageURL)
    let viewNames = Set(primaryLoaded.views.map(\.name))
    expect(viewNames.contains("轻量清单") && viewNames.contains("项目工程"), "missing built-in view presets: \(viewNames)")
    expect(primaryLoaded.snapshot.schema.columns.count == 21, "expected 21 task columns, got \(primaryLoaded.snapshot.schema.columns.count)")

    // 2. Idempotent re-open
    let second = try FocalMTableSchemaBootstrap.bootstrap(vaultRootURL: tempVault, sidecarPolicy: sidecarPolicy)
    expect(second.didCreate == false, "second bootstrap must be idempotent")
    expect(second.catalog.tables.count == 3, "reopen must preserve 3 tables")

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
    print("Bridge CLT verification PASSED (tables=3, views=2, columns=21, roundtrip=OK).")
}

do {
    try run()
} catch {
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
