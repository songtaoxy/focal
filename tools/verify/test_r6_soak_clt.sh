#!/usr/bin/env bash
set -euo pipefail

# Lightweight fast soak verification harness for Focal v4.0 R6 (F10):
# Exercises continuous edit -> bidirectional sync -> anti-loop ingest -> baseline diff
# across 120 iterations and asserts:
# - Zero ping-pong / infinite loop (0 follow-up updates after write-back/ingest)
# - Byte-for-byte Markdown body preservation
# - Bounded RSS memory growth after warmup
# - Fast completion and clean baseline restore

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
BUILD_ROOT="${REPO_ROOT}/ops/.generated/clt-build/debug"
MODULES_OUT="${BUILD_ROOT}/modules"

for mod in FocalCore FocalVaultBridge MTableKernel; do
  if [ ! -f "${MODULES_OUT}/${mod}.swiftmodule" ]; then
    echo "Error: missing ${mod}.swiftmodule in ${MODULES_OUT}. Run bash ops/release/build_mac_app_clt.sh debug first." >&2
    exit 1
  fi
done

WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT

cat > "${WORK_DIR}/main.swift" <<'SWIFT'
import Darwin
import FocalCore
import FocalVaultBridge
import Foundation
import MTableKernel

func expect(_ condition: @autoclosure () throws -> Bool, _ message: String) rethrows {
    if !(try condition()) {
        fputs("FAIL: \(message)\n", stderr)
        exit(1)
    }
}

func currentRSSBytes() -> UInt64 {
    var usage = rusage()
    guard getrusage(RUSAGE_SELF, &usage) == 0 else { return 0 }
    return UInt64(max(0, usage.ru_maxrss))
}

func extractBody(from markdown: String) -> String {
    let lines = markdown.components(separatedBy: "\n")
    guard lines.first?.trimmingCharacters(in: .whitespaces) == "---" else { return markdown }
    if let endIdx = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) {
        return lines[(endIdx + 1)...].joined(separator: "\n")
    }
    return markdown
}

func writeTaskMD(at url: URL, id: String, title: String, status: String, due: String, estMin: Int, actMin: Int, body: String) throws {
    let content = [
        "---",
        "id: \(id)",
        "task: Y",
        "title: \(title)",
        "status: \(status)",
        "due: \(due)",
        "est_min: \(estMin)",
        "act_min: \(actMin)",
        "---"
    ].joined(separator: "\n") + "\n" + body
    try content.write(to: url, atomically: true, encoding: .utf8)
}

func runSoak() async throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("focal-r6-soak-\(UUID().uuidString)")
    let sidecarRoot = fm.temporaryDirectory.appendingPathComponent("focal-r6-sidecar-\(UUID().uuidString)")
    let tasksDir = root.appendingPathComponent("tasks", isDirectory: true)
    defer {
        try? fm.removeItem(at: root)
        try? fm.removeItem(at: sidecarRoot)
    }
    try fm.createDirectory(at: tasksDir, withIntermediateDirectories: true)

    let policy = SidecarLocationPolicy.forHost(
        appIdentifier: "com.focal.r6.soak",
        applicationSupportRootURL: sidecarRoot.appendingPathComponent("AppSupport"),
        cachesRootURL: sidecarRoot.appendingPathComponent("Caches")
    )

    let taskCount = 12
    let iterations = 120
    var bodies: [String: String] = [:]
    var urls: [String: URL] = [:]

    for i in 1...taskCount {
        let uid = String(format: "TSK-SOAK-%03d", i)
        let body = "Soak task \(i) 正文：绝不丢失。\n保留 Unicode ✓ αβγ #\(i)\n"
        let url = tasksDir.appendingPathComponent("\(uid).md")
        try writeTaskMD(at: url, id: uid, title: "Soak 任务 \(i)", status: "todo", due: "2026-12-10", estMin: 60, actMin: 0, body: body)
        bodies[uid] = body
        urls[uid] = url
    }

    let sync0 = try await VaultSyncCoordinator.open(vaultRootURL: root, sidecarPolicy: policy)
    let seed = try await sync0.ingestMarkdownChanges()
    expect(seed.errors.isEmpty && seed.insertedCount == taskCount, "seed ingest mismatch: \(seed)")

    let seededRows = LegacyPackageReader.snapshotRows(await sync0.store.snapshot)
    var rowIDs: [String: RowID] = [:]
    for row in seededRows {
        if let uid = row.rawCells[FocalMTableColumns.uid] ?? nil {
            rowIDs[uid] = row.id
            _ = try await sync0.applyMTableEdit(
                rowID: row.id,
                updates: [
                    FocalMTableColumns.due: "2026-12-10",
                    FocalMTableColumns.estMin: "60",
                    FocalMTableColumns.actMin: "0"
                ],
                writeBackImmediately: false
            )
        }
    }
    expect(rowIDs.count == taskCount, "expected \(taskCount) rowIDs, got \(rowIDs.count)")

    let baselineCoord = FocalBaselineCoordinator(vaultRootURL: root, sidecarPolicy: policy)
    let baseline = try await baselineCoord.createBaseline(title: "R6 Soak Baseline", slug: "r6-soak", note: "soak", isPinned: true)
    let sync = try await VaultSyncCoordinator.open(vaultRootURL: root, sidecarPolicy: policy)

    let startedAt = Date()
    var warmupRSS: UInt64 = 0
    var maxRSSAfterWarmup: UInt64 = 0
    var antiLoopChecks = 0

    for iter in 1...iterations {
        let idx = ((iter - 1) % taskCount) + 1
        let uid = String(format: "TSK-SOAK-%03d", idx)
        guard let rowID = rowIDs[uid], let mdURL = urls[uid], let origBody = bodies[uid] else {
            expect(false, "missing fixture for \(uid)")
            return
        }
        let day = 10 + (iter % 10)
        let newDue = String(format: "2026-12-%02d", day)
        let newEst = 60 + (iter % 5) * 15
        let newAct = (iter % 4) * 15
        let newStatus = (iter % 3 == 0) ? "doing" : "todo"

        if iter % 2 == 1 {
            // Table -> MD immediate write-back, then verify zero echo loop on re-ingest
            _ = try await sync.applyMTableEdit(
                rowID: rowID,
                updates: [
                    FocalMTableColumns.due: newDue,
                    FocalMTableColumns.estMin: String(newEst),
                    FocalMTableColumns.actMin: String(newAct),
                    FocalMTableColumns.status: newStatus
                ],
                writeBackImmediately: true
            )
            let echo = try await sync.ingestMarkdownChanges()
            expect(echo.errors.isEmpty && echo.insertedCount == 0 && echo.updatedCount == 0, "echo loop at iter \(iter): \(echo)")
            antiLoopChecks += 1
        } else {
            // MD -> Table ingest, then verify second ingest is a complete no-op
            try writeTaskMD(at: mdURL, id: uid, title: "Soak 任务 \(idx)", status: newStatus, due: newDue, estMin: newEst, actMin: newAct, body: origBody)
            let first = try await sync.ingestMarkdownChanges()
            expect(first.errors.isEmpty, "md ingest errors at iter \(iter): \(first.errors)")
            let second = try await sync.ingestMarkdownChanges()
            expect(second.errors.isEmpty && second.insertedCount == 0 && second.updatedCount == 0, "md second ingest loop at iter \(iter): \(second)")
            antiLoopChecks += 1
        }

        if iter % 10 == 0 {
            let diff = try baselineCoord.diffAgainstBaseline(id: baseline.id)
            expect(diff.rowBadges.count <= taskCount, "unexpected baseline diff badge count at iter \(iter): \(diff.rowBadges.count)")
            let snap = await sync.store.snapshot
            expect(snap.rowCount == taskCount, "row count drifted at iter \(iter): \(snap.rowCount)")
        }

        if iter == 20 {
            warmupRSS = currentRSSBytes()
            maxRSSAfterWarmup = warmupRSS
        } else if iter > 20 && iter % 20 == 0 {
            let rss = currentRSSBytes()
            if rss > maxRSSAfterWarmup { maxRSSAfterWarmup = rss }
        }
    }

    let elapsed = Date().timeIntervalSince(startedAt)
    expect(elapsed < 30.0, "soak loop too slow (possible livelock): \(elapsed)s")

    let rssGrowthMB = Double(maxRSSAfterWarmup > warmupRSS ? (maxRSSAfterWarmup - warmupRSS) : 0) / (1024.0 * 1024.0)
    expect(rssGrowthMB <= 32.0, "RSS grew excessively after warmup: \(String(format: "%.2f", rssGrowthMB)) MB")

    // Verify all markdown bodies remain byte-for-byte intact
    for (uid, url) in urls {
        let md = try String(contentsOf: url, encoding: .utf8)
        expect(extractBody(from: md) == bodies[uid], "body corrupted for \(uid)")
    }

    // Verify clean restore
    let restore = try await baselineCoord.restoreBaseline(id: baseline.id, syncCoordinator: sync)
    expect(restore.autoPreRestoreBaseline != nil, "restore must create autoPreRestore backup")
    let pkgURL = root.appendingPathComponent(FocalMTableIdentifiers.packageDirectoryName, isDirectory: true)
    let restoredRows = LegacyPackageReader.snapshotRows(try LegacyPackageReader.load(at: pkgURL).snapshot)
    expect(restoredRows.count == taskCount, "restored row count mismatch: \(restoredRows.count)")

    print(String(format: "PASS: r6_soak_clt (iters=%d, anti_loop=%d, elapsed=%.2fs, rss_growth=%.2fMB, bodies_intact=%d, restore=OK)", iterations, antiLoopChecks, elapsed, rssGrowthMB, taskCount))
}

try await runSoak()
SWIFT

SDK_PATH="$(xcrun --show-sdk-path)"
ARCH="$(uname -m)"
TARGET="${ARCH}-apple-macosx15.0"

swiftc -swift-version 6 -strict-concurrency=complete -sdk "$SDK_PATH" -target "$TARGET" \
  -I "$MODULES_OUT" \
  -L "$BUILD_ROOT" \
  -lFocalVaultBridge -lFocalCore -lMTableKernel \
  -framework CryptoKit -framework Foundation -lsqlite3 \
  "${WORK_DIR}/main.swift" \
  -o "${WORK_DIR}/r6_soak_test"

"${WORK_DIR}/r6_soak_test"
