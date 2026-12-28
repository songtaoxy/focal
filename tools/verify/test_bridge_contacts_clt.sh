#!/usr/bin/env bash
set -euo pipefail

# CLT regression harness for Focal P1 contacts sub-table schema (`tbl_contacts`),
# `FocalContactReferenceCodec`, and idempotent migration from legacy `.text` people columns.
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

    // 1. Verify contacts identifiers & 9-column schema
    expect(FocalMTableIdentifiers.contactsTableID == "tbl_contacts", "contactsTableID mismatch")
    expect(FocalMTableIdentifiers.contactsDatasetID == DatasetID("ds_focal_contacts"), "contactsDatasetID mismatch")

    let cSchema = FocalMTableSchemaBootstrap.contactsSchema
    expect(cSchema.columns.count == 9, "expected 9 contact columns, got \(cSchema.columns.count)")
    let cByID = Dictionary(uniqueKeysWithValues: cSchema.columns.map { ($0.id, $0) })
    expect(cByID[FocalMTableColumns.contactUID]?.typeID == ExtendedFieldTypeID.uniqueID.fieldTypeID, "uid must be uniqueID")
    expect(cByID[FocalMTableColumns.contactUID]?.isReadOnly == true, "uid must be read-only")
    expect(cByID[FocalMTableColumns.contactName]?.typeID == .text && cByID[FocalMTableColumns.contactName]?.isPrimary == true, "name must be primary text")
    expect(cByID[FocalMTableColumns.contactHandle]?.typeID == .text, "handle must be text")
    expect(cByID[FocalMTableColumns.contactRole]?.typeID == .text, "role must be text")
    expect(cByID[FocalMTableColumns.contactDept]?.typeID == .text, "dept must be text")
    expect(cByID[FocalMTableColumns.contactPhone]?.typeID == ExtendedFieldTypeID.phone.fieldTypeID, "phone must be phone")
    expect(cByID[FocalMTableColumns.contactEmail]?.typeID == ExtendedFieldTypeID.email.fieldTypeID, "email must be email")
    expect(cByID[FocalMTableColumns.contactStatus]?.typeID == .singleSelect, "status must be singleSelect")
    expect(cByID[FocalMTableColumns.contactStatus]?.options.map(\.id) == ["active", "inactive"], "status options mismatch")
    expect(cByID[FocalMTableColumns.contactRemark]?.typeID == .text, "remark must be text")

    // 2. Verify tasksSchema people reference upgrade & helper sets
    expect(FocalMTableColumns.peopleSingleColumns == [FocalMTableColumns.owner, FocalMTableColumns.reporter, FocalMTableColumns.reviewer], "peopleSingleColumns mismatch")
    expect(FocalMTableColumns.peopleMultiColumns == [FocalMTableColumns.members, FocalMTableColumns.watchers], "peopleMultiColumns mismatch")
    let tByID = Dictionary(uniqueKeysWithValues: FocalMTableSchemaBootstrap.tasksSchema.columns.map { ($0.id, $0) })
    for colID in FocalMTableColumns.peopleSingleColumns {
        let col = tByID[colID]!
        expect(col.typeID == .reference, "\(colID.rawValue) must be .reference")
        expect(col.referenceTargetTableID == "tbl_contacts", "\(colID.rawValue) must target tbl_contacts")
        expect(col.referenceTitleColumnID == FocalMTableColumns.contactName, "\(colID.rawValue) title column must be col_contact_name")
    }

    // 3. Verify FocalContactReferenceCodec round-trip, displayName, list codec, and row matching
    let rowA: (id: RowID, rawCells: [ColumnID: String?]) = (
        id: RowID("CNT-001"),
        rawCells: [
            FocalMTableColumns.contactUID: "UID-CNT-001",
            FocalMTableColumns.contactName: "张三",
            FocalMTableColumns.contactHandle: "@zhangsan"
        ]
    )
    let rowB: (id: RowID, rawCells: [ColumnID: String?]) = (
        id: RowID("CNT-002"),
        rawCells: [
            FocalMTableColumns.contactUID: "UID-CNT-002",
            FocalMTableColumns.contactName: "李四",
            FocalMTableColumns.contactHandle: "ls"
        ]
    )
    let contacts = [rowA, rowB]

    let target = FocalContactReferenceCodec.makeTarget(rowID: rowA.id, name: "张三")
    let encoded = FocalContactReferenceCodec.encode(target)
    expect(!encoded.contains("\n") && !encoded.contains("\t"), "encoded ref JSON must be TSV-safe")
    let decoded = FocalContactReferenceCodec.decode(encoded)
    expect(decoded == target, "reference target round-trip mismatch")
    expect(FocalContactReferenceCodec.displayName(from: encoded) == "张三", "displayName from JSON mismatch")
    let emptyTitleJSON = FocalContactReferenceCodec.encode(
        ReferenceTarget(providerID: "focal", workspaceID: "local", objectType: "tbl_contacts", objectID: "CNT-999", fallbackTitle: "")
    )
    expect(FocalContactReferenceCodec.displayName(from: emptyTitleJSON) == "CNT-999", "displayName must fall back to objectID")
    expect(FocalContactReferenceCodec.decode("普通文本") == nil, "plain text must not decode as ReferenceTarget")
    expect(FocalContactReferenceCodec.decode("{bad json}") == nil, "malformed JSON must return nil")
    expect(FocalContactReferenceCodec.displayName(from: " 普通文本 ") == "普通文本", "displayName for plain text mismatch")
    expect(FocalContactReferenceCodec.displayName(from: nil) == "", "displayName for nil must be empty")

    expect(FocalContactReferenceCodec.encodeList(["张三", " 李四 ", "张三", ""]) == "张三, 李四", "encodeList must trim and dedup")
    expect(FocalContactReferenceCodec.decodeList("张三，李四, 张三; 王五") == ["张三", "李四", "王五"], "decodeList must handle CN/EN delimiters")
    expect(FocalContactReferenceCodec.decodeList("[alice, bob, alice]") == ["alice", "bob"], "decodeList must strip YAML brackets")

    expect(FocalContactReferenceCodec.matchContactRow(for: encoded, in: contacts)?.id == rowA.id, "match by JSON objectID failed")
    let staleIDJSON = FocalContactReferenceCodec.encode(
        ReferenceTarget(providerID: "focal", workspaceID: "local", objectType: "tbl_contacts", objectID: "MISSING", fallbackTitle: "李四")
    )
    expect(FocalContactReferenceCodec.matchContactRow(for: staleIDJSON, in: contacts)?.id == rowB.id, "match by JSON fallbackTitle failed")
    expect(FocalContactReferenceCodec.matchContactRow(for: "CNT-002", in: contacts)?.id == rowB.id, "match by row ID failed")
    expect(FocalContactReferenceCodec.matchContactRow(for: "UID-CNT-001", in: contacts)?.id == rowA.id, "match by contact UID failed")
    expect(FocalContactReferenceCodec.matchContactRow(for: "张三", in: contacts)?.id == rowA.id, "match by name failed")
    expect(FocalContactReferenceCodec.matchContactRow(for: "ZHANGSAN", in: contacts)?.id == rowA.id, "match by handle without @ failed")
    expect(FocalContactReferenceCodec.matchContactRow(for: "@LS", in: contacts)?.id == rowB.id, "match by handle with @ failed")
    expect(FocalContactReferenceCodec.matchContactRow(for: "nobody", in: contacts) == nil, "unknown token must return nil")

    // 4. Existing 3-table focal.mtable with `.text` people columns -> idempotent migration
    let tempVault = fm.temporaryDirectory.appendingPathComponent("focal-contacts-mig-\(UUID().uuidString)")
    let tempSidecar = fm.temporaryDirectory.appendingPathComponent("focal-contacts-sidecar-\(UUID().uuidString)")
    defer {
        try? fm.removeItem(at: tempVault)
        try? fm.removeItem(at: tempSidecar)
    }
    try fm.createDirectory(at: tempVault, withIntermediateDirectories: true)
    let pkgURL = FocalMTableSchemaBootstrap.packageURL(in: tempVault)

    let legacyTextColumns = FocalMTableSchemaBootstrap.tasksSchema.columns.map { col -> ColumnDefinition in
        FocalMTableColumns.peopleSingleColumns.contains(col.id) ? col.withType(.text).withReferenceConfig(tableID: nil, titleColumnID: nil) : col
    }
    let legacyTaskSchema = TableSchema(columns: legacyTextColumns)
    let rowID = RowID("TSK20261228000000001-CNT1-001")
    _ = try PackageStore.create(
        at: pkgURL,
        datasetID: FocalMTableIdentifiers.tasksDatasetID,
        schema: legacyTaskSchema,
        rows: [(id: rowID, rawCells: [
            FocalMTableColumns.uid: rowID.rawValue,
            FocalMTableColumns.title: "存量三人引用任务",
            FocalMTableColumns.owner: "张三",
            FocalMTableColumns.reporter: "ls",
            FocalMTableColumns.reviewer: "王五"
        ])],
        views: FocalMTableSchemaBootstrap.taskViewPresets
    )
    _ = try PackageMultiTableStore.addTable(
        title: "项目表", tableID: FocalMTableIdentifiers.projectsTableID, datasetID: FocalMTableIdentifiers.projectsDatasetID,
        schema: FocalMTableSchemaBootstrap.projectsSchema, rows: [], to: pkgURL
    )
    _ = try PackageMultiTableStore.addTable(
        title: "统计分析", tableID: FocalMTableIdentifiers.analyticsTableID, datasetID: FocalMTableIdentifiers.analyticsDatasetID,
        schema: FocalMTableSchemaBootstrap.analyticsSchema, rows: [], to: pkgURL
    )

    let mig1 = try FocalMTableSchemaBootstrap.migrateExistingPackageIfNeeded(at: pkgURL)
    expect(mig1.didMutate, "migration must mutate legacy 3-table package")
    expect(mig1.addedTableIDs == ["tbl_contacts"], "expected tbl_contacts added, got \(mig1.addedTableIDs)")
    expect(mig1.addedColumnIDs.isEmpty, "expected no missing task columns, got \(mig1.addedColumnIDs)")
    expect(Set(mig1.upgradedReferenceColumnIDs) == FocalMTableColumns.peopleSingleColumns, "expected owner/reporter/reviewer upgraded, got \(mig1.upgradedReferenceColumnIDs)")

    let loaded = try LegacyPackageReader.load(at: pkgURL)
    let loadedByID = Dictionary(uniqueKeysWithValues: loaded.snapshot.schema.columns.map { ($0.id, $0) })
    for colID in FocalMTableColumns.peopleSingleColumns {
        let col = loadedByID[colID]!
        expect(col.typeID == .reference, "migrated \(colID.rawValue) must be .reference")
        expect(col.referenceTargetTableID == "tbl_contacts", "migrated \(colID.rawValue) must target tbl_contacts")
        expect(col.referenceTitleColumnID == FocalMTableColumns.contactName, "migrated \(colID.rawValue) title column mismatch")
    }
    let preserved = LegacyPackageReader.snapshotRows(loaded.snapshot).first { $0.id == rowID }!
    expect(preserved.rawCells[FocalMTableColumns.owner] == "张三", "owner TSV text must be preserved")
    expect(preserved.rawCells[FocalMTableColumns.reporter] == "ls", "reporter TSV text must be preserved")
    expect(preserved.rawCells[FocalMTableColumns.reviewer] == "王五", "reviewer TSV text must be preserved")

    let catalog = try PackageMultiTableStore.loadCatalog(at: pkgURL)
    expect(Set(catalog.tables.map(\.id)) == Set(["primary", "tbl_projects", "tbl_analytics", "tbl_contacts"]), "migrated catalog must have 4 tables")
    let contactsEntry = catalog.tables.first { $0.id == "tbl_contacts" }!
    let contactsLoaded = try PackageMultiTableStore.loadTable(entry: contactsEntry, in: pkgURL)
    expect(contactsLoaded.snapshot.schema.columns.count == 9, "migrated tbl_contacts must have 9 columns")

    // Second migration must be a strict zero-write no-op
    let manifestBefore = try Data(contentsOf: pkgURL.appendingPathComponent("manifest.json"))
    let tablesBefore = try Data(contentsOf: pkgURL.appendingPathComponent("tables.json"))
    let mig2 = try FocalMTableSchemaBootstrap.migrateExistingPackageIfNeeded(at: pkgURL)
    expect(!mig2.didMutate && mig2.addedTableIDs.isEmpty && mig2.upgradedReferenceColumnIDs.isEmpty, "second migration must be a no-op")
    let manifestAfter = try Data(contentsOf: pkgURL.appendingPathComponent("manifest.json"))
    let tablesAfter = try Data(contentsOf: pkgURL.appendingPathComponent("tables.json"))
    expect(manifestBefore == manifestAfter && tablesBefore == tablesAfter, "idempotent second migration must not rewrite manifest.json or tables.json")

    let sidecarPolicy = SidecarLocationPolicy.forHost(
        appIdentifier: "com.focal.app.contacts.test",
        applicationSupportRootURL: tempSidecar.appendingPathComponent("AppSupport"),
        cachesRootURL: tempSidecar.appendingPathComponent("Caches")
    )
    let reopened = try FocalMTableSchemaBootstrap.bootstrap(vaultRootURL: tempVault, sidecarPolicy: sidecarPolicy)
    expect(!reopened.didCreate && reopened.catalog.tables.count == 4, "bootstrap reopen must preserve 4 tables")

    print("Bridge P1 contacts schema, codec & migration CLT verification PASSED (tables=4, contactsCols=9, idempotent=OK).")
}

final class TestOutcome: @unchecked Sendable { var error: Error? }
let semaphore = DispatchSemaphore(value: 0)
let outcome = TestOutcome()
Task.detached {
    do { try await run() } catch { outcome.error = error }
    semaphore.signal()
}
if semaphore.wait(timeout: .now() + 30) == .timedOut {
    fputs("FAIL: bridge P1 contacts test timed out\n", stderr); exit(1)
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
  -o "${WORK_DIR}/bridge_contacts_test" \
  "${WORK_DIR}/main.swift" \
  "${BUILD_ROOT}/libFocalVaultBridge.a" \
  "${BUILD_ROOT}/libMTableKernel.a" \
  "${BUILD_ROOT}/libFocalCore.a" \
  -lsqlite3

"${WORK_DIR}/bridge_contacts_test"
