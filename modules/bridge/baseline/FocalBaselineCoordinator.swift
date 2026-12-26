import Foundation
import FocalCore
import MTableKernel

/// Pure value-type read-only variance badge computed for a task row against a baseline.
public struct FocalBaselineRowBadge: Sendable, Equatable, Hashable, Codable {
    public let rowID: RowID
    public let scope: RowBaselineDiffScope
    public let delayDays: Int?
    public let delayLabel: String?
    public let effortDeltaMinutes: Double?
    public let effortDeltaRatio: Double?
    public let effortHoursLabel: String?
    public let effortPercentLabel: String?

    public init(rowID: RowID, scope: RowBaselineDiffScope, delayDays: Int? = nil, effortDeltaMinutes: Double? = nil, effortDeltaRatio: Double? = nil) {
        self.rowID = rowID; self.scope = scope; self.delayDays = delayDays
        self.delayLabel = delayDays.flatMap { $0 == 0 ? nil : ($0 > 0 ? "+\($0)d" : "\($0)d") }
        self.effortDeltaMinutes = effortDeltaMinutes; self.effortDeltaRatio = effortDeltaRatio
        self.effortHoursLabel = effortDeltaMinutes.flatMap(Self.formatHoursDelta)
        self.effortPercentLabel = effortDeltaRatio.flatMap { pct in
            let v = Int((pct * 100.0).rounded())
            return v == 0 ? nil : (v > 0 ? "+\(v)%" : "\(v)%")
        }
    }

    public var isDelayed: Bool { (delayDays ?? 0) > 0 }
    public var hasVariance: Bool { scope != .modified || delayLabel != nil || effortHoursLabel != nil || effortPercentLabel != nil }

    public static func from(rowDiff: RowBaselineDiff) -> FocalBaselineRowBadge {
        guard rowDiff.scope == .modified else { return FocalBaselineRowBadge(rowID: rowDiff.rowID, scope: rowDiff.scope) }
        let delayDays = [FocalMTableColumns.due, FocalMTableColumns.sched, FocalMTableColumns.start].lazy.compactMap { col -> Int? in
            if case .dateDrift(let days, _) = rowDiff.cellDiffs[col]?.kind, days != 0 { return days }
            return nil
        }.first
        let effort = extractEffortDelta(from: rowDiff.cellDiffs)
        return FocalBaselineRowBadge(rowID: rowDiff.rowID, scope: .modified, delayDays: delayDays, effortDeltaMinutes: effort.0, effortDeltaRatio: effort.1)
    }

    private static func extractEffortDelta(from diffs: [ColumnID: CellBaselineDiff]) -> (Double?, Double?) {
        for col in [FocalMTableColumns.estMin, FocalMTableColumns.actMin] {
            guard let cell = diffs[col] else { continue }
            if let base = parseMinutes(cell.baselineRaw), let curr = parseMinutes(cell.currentRaw) {
                let delta = curr - base
                guard abs(delta) > 1e-9 else { continue }
                return (delta, base > 0 ? delta / base : nil)
            }
            if case .numericDelta(let delta, let ratio, _) = cell.kind {
                let mins = NSDecimalNumber(decimal: delta).doubleValue
                return (abs(mins) > 1e-9 ? mins : nil, ratio)
            }
        }
        return (nil, nil)
    }

    private static func parseMinutes(_ raw: String?) -> Double? {
        guard let text = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        if let direct = Double(text), direct.isFinite { return direct }
        let lower = text.lowercased()
        if lower.hasSuffix("h"), let hrs = Double(lower.dropLast()), hrs.isFinite { return hrs * 60.0 }
        if lower.hasSuffix("m"), let mins = Double(lower.dropLast()), mins.isFinite { return mins }
        return nil
    }

    private static func formatHoursDelta(_ deltaMinutes: Double) -> String? {
        let hours = deltaMinutes / 60.0
        guard abs(hours) >= 0.005 else { return nil }
        let rounded = (hours * 10.0).rounded() / 10.0
        let sign = rounded > 0 ? "+" : ""
        return abs(rounded.rounded() - rounded) < 1e-6 ? "\(sign)\(Int(rounded.rounded()))h" : "\(sign)\(String(format: "%.1f", rounded))h"
    }
}

/// Recommended Git tag command generated purely as text (never spawns `/usr/bin/git`).
public struct FocalBaselineGitTagSuggestion: Sendable, Equatable {
    public let baselineID: String
    public let tagName: String
    public let command: String

    public static func forRecord(_ record: BaselineRecord) -> FocalBaselineGitTagSuggestion {
        let slug = BaselinePathHelper.sanitizeSlug(record.slug.isEmpty ? record.title : record.slug)
        let tagName = "focal-baseline/\(slug)"
        let safeMsg = record.title.replacingOccurrences(of: "\"", with: "\\\"")
        return FocalBaselineGitTagSuggestion(baselineID: record.id, tagName: tagName, command: "git tag -a \(tagName) -m \"\(safeMsg)\"")
    }
}

/// Aggregated semantic diff report and precomputed row badges against a baseline.
public struct FocalBaselineDiffResult: Sendable {
    public let baselineID: String
    public let baselineTitle: String
    public let packageDiff: PackageBaselineDiff
    public let primaryTableDiff: TableBaselineDiff?
    public let rowBadges: [RowID: FocalBaselineRowBadge]

    public func badge(for rowID: RowID) -> FocalBaselineRowBadge? { rowBadges[rowID] }
}

/// Result returned by `FocalBaselineCoordinator.restoreBaseline`.
public struct FocalBaselineRestoreResult: Sendable {
    public let restoreReport: BaselineRestoreReport
    public let affectedRowCount: Int
    public let alignedMarkdownResults: [MTableToMDWriteResult]
    public let preservedUnlinkedMarkdownPaths: [String]
    public let recommendedGitTag: FocalBaselineGitTagSuggestion?

    public var autoPreRestoreBaseline: BaselineRecord? { restoreReport.autoPreRestoreBaseline }
}

/// Cross-platform bridge actor wrapping `PackageBaselineStore`, `BaselineDiffEngine`, and safe YAML alignment.
public actor FocalBaselineCoordinator {
    public let vaultRootURL: URL
    public let packageURL: URL
    public let sidecarPolicy: SidecarLocationPolicy
    public let storagePolicy: StoragePolicyConfig

    public init(
        vaultRootURL: URL,
        sidecarPolicy: SidecarLocationPolicy = FocalMTableSchemaBootstrap.defaultSidecarPolicy(),
        storagePolicy: StoragePolicyConfig = .default
    ) {
        let stdVault = vaultRootURL.standardizedFileURL
        self.vaultRootURL = stdVault
        self.packageURL = stdVault.appendingPathComponent(FocalMTableIdentifiers.packageDirectoryName, isDirectory: true)
        self.sidecarPolicy = sidecarPolicy
        self.storagePolicy = storagePolicy
    }

    public func createBaseline(
        title: String, slug: String? = nil, note: String? = nil, isPinned: Bool = false,
        creatorNode: String = "MAC1", gitContext: BaselineGitContext? = nil, createdAt: Date = Date()
    ) async throws -> BaselineRecord {
        try await PackageBaselineStore.createBaseline(
            at: packageURL, title: title, slug: slug, note: note, kind: .manual,
            isPinned: isPinned, creatorNode: creatorNode, gitContext: gitContext, createdAt: createdAt, policy: storagePolicy
        )
    }

    public nonisolated func listBaselines() throws -> [BaselineRecord] {
        try PackageBaselineStore.listBaselines(at: packageURL, policy: storagePolicy)
    }

    public nonisolated func loadBaselineSnapshot(id: String) throws -> BaselineLoadedSnapshot {
        try PackageBaselineStore.loadBaselineSnapshot(id: id, at: packageURL, policy: storagePolicy)
    }

    public nonisolated func recommendedGitTag(for record: BaselineRecord) -> FocalBaselineGitTagSuggestion {
        FocalBaselineGitTagSuggestion.forRecord(record)
    }

    public func normalizeForGit() async throws -> BaselineNormalizationReport {
        try await PackageBaselineStore.normalizeForGit(at: packageURL, policy: storagePolicy)
    }

    public nonisolated func diffAgainstBaseline(
        id: String, currentTables: [String: DatasetSnapshot]? = nil, registry: FieldRegistry = .shared
    ) throws -> FocalBaselineDiffResult {
        let baseline = try PackageBaselineStore.loadBaselineSnapshot(id: id, at: packageURL, policy: storagePolicy)
        let targets: [String: DatasetSnapshot]
        if let currentTables {
            targets = currentTables
        } else {
            let catalog = try PackageMultiTableStore.loadCatalog(at: packageURL, policy: storagePolicy)
            targets = try Dictionary(uniqueKeysWithValues: catalog.tables.map {
                ($0.id, try PackageMultiTableStore.loadTable(entry: $0, in: packageURL, policy: storagePolicy).snapshot)
            })
        }
        let pkgDiff = BaselineDiffEngine.diffPackage(baseline: baseline, targetTables: targets, registry: registry)
        let primaryDiff = pkgDiff.tableDiff(for: FocalMTableIdentifiers.primaryTableID)
        var badges: [RowID: FocalBaselineRowBadge] = [:]
        if let primaryDiff {
            for (rowID, rowDiff) in primaryDiff.modifiedRows { badges[rowID] = FocalBaselineRowBadge.from(rowDiff: rowDiff) }
            for rowID in primaryDiff.addedRowIDs { badges[rowID] = FocalBaselineRowBadge(rowID: rowID, scope: .added) }
            for removed in primaryDiff.removedRows { badges[removed.rowID] = FocalBaselineRowBadge(rowID: removed.rowID, scope: .removed) }
        }
        return FocalBaselineDiffResult(baselineID: baseline.sourceID, baselineTitle: baseline.title, packageDiff: pkgDiff, primaryTableDiff: primaryDiff, rowBadges: badges)
    }

    /// Restores a baseline non-destructively (auto pre-restore backup) and aligns affected `.md` YAML headers.
    /// Never deletes any `.md` body file.
    public func restoreBaseline(
        id: String, tableIDs: Set<String>? = nil, syncCoordinator: VaultSyncCoordinator? = nil,
        creatorNode: String = "MAC1", now: Date = Date(), alignMarkdownYAML: Bool = true
    ) async throws -> FocalBaselineRestoreResult {
        let preRows = (try? loadPrimaryRows()) ?? [:]
        let report = try await PackageBaselineStore.restoreBaseline(
            id: id, at: packageURL, tableIDs: tableIDs, creatorNode: creatorNode, now: now, policy: storagePolicy
        )
        var writeResults: [MTableToMDWriteResult] = []
        var preservedPaths: [String] = []
        var affectedCount = 0

        if alignMarkdownYAML, report.restoredTableIDs.contains(FocalMTableIdentifiers.primaryTableID) {
            let postRows = try loadPrimaryRows()
            let reopenedStore = try PackageStore.open(at: packageURL, policy: storagePolicy)
            let watermarks: VaultSyncWatermarkStore = if let syncCoordinator { syncCoordinator.watermarks } else { try VaultSyncWatermarkStore(vaultRootURL: vaultRootURL, sidecarPolicy: sidecarPolicy) }
            let idIndex: FocalIDPrefixIndex = if let syncCoordinator { syncCoordinator.idIndex } else { FocalIDPrefixIndex.build(vaultRootURL: vaultRootURL) }
            let activeSync = VaultSyncCoordinator(vaultRootURL: vaultRootURL, store: reopenedStore, watermarks: watermarks, idIndex: idIndex)

            for (rowID, postCells) in postRows.sorted(by: { $0.key.rawValue < $1.key.rawValue }) {
                let updates = changedCells(previous: preRows[rowID], next: postCells)
                guard !updates.isEmpty else { continue }
                affectedCount += 1
                let source = (postCells[FocalMTableColumns.sourceMD] ?? nil)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                guard !source.isEmpty else { continue }
                writeResults.append(try await activeSync.applyMTableEdit(rowID: rowID, updates: updates, writeBackImmediately: true))
            }
            for (rowID, oldCells) in preRows.sorted(by: { $0.key.rawValue < $1.key.rawValue }) where postRows[rowID] == nil {
                if let rel = (oldCells[FocalMTableColumns.sourceMD] ?? nil)?.trimmingCharacters(in: .whitespacesAndNewlines), !rel.isEmpty {
                    preservedPaths.append(rel)
                }
            }
        }
        let targetRecord = (try? listBaselines())?.first(where: { $0.id == id })
        return FocalBaselineRestoreResult(
            restoreReport: report, affectedRowCount: affectedCount, alignedMarkdownResults: writeResults,
            preservedUnlinkedMarkdownPaths: preservedPaths, recommendedGitTag: targetRecord.map(FocalBaselineGitTagSuggestion.forRecord)
        )
    }

    private nonisolated func loadPrimaryRows() throws -> [RowID: [ColumnID: String?]] {
        let loaded = try LegacyPackageReader.load(at: packageURL, policy: storagePolicy)
        return Dictionary(uniqueKeysWithValues: LegacyPackageReader.snapshotRows(loaded.snapshot).map { ($0.id, $0.rawCells) })
    }

    private nonisolated func changedCells(previous: [ColumnID: String?]?, next: [ColumnID: String?]) -> [ColumnID: String?] {
        guard let previous else { return next }
        var diff: [ColumnID: String?] = [:]
        for col in Set(previous.keys).union(next.keys) where (previous[col] ?? nil) != (next[col] ?? nil) { diff[col] = next[col] ?? nil }
        return diff
    }
}
