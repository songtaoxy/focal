#if os(iOS)
import Combine
import FocalCore
import FocalDesign
import FocalVaultBridge
import Foundation
import MTableKernel

/// Projected single task row read directly from `MTableKernel` snapshots on iOS.
struct iOSFocalTaskRow: Identifiable, Equatable {
    let id: RowID, uid: String, title: String, status: TaskStatus, priority: Priority?
    let progress: Int, weight: Double, estimatedMinutes: Int, actualMinutes: Int
    let due: String?, scheduled: String?, doneAt: String?, projectKey: String, sourcePath: String?
    let isPrivate: Bool, isICloudDownloading: Bool, hasChildren: Bool
}

/// Grouped projection of `iOSFocalTaskRow` items with weighted progress rollup.
struct iOSFocalTaskGroup: Identifiable, Equatable {
    let id: String, title: String, items: [iOSFocalTaskRow]
    let weightedProgressPercent: Int, doneCount: Int, totalCount: Int
}

/// Aggregate rollup metrics across the active iOS `focal.mtable` workspace.
struct iOSFocalProgressSummary: Equatable {
    var totalCount = 0, doneCount = 0, estimatedMinutes = 0, actualMinutes = 0, weightedProgressPercent = 0
}

/// iOS main-actor bridge connecting `FocalVaultBridge` (`focal.mtable` + App Group sidecars)
/// with `iOSFocusListView`, `iOSFocusTaskListSection`, and `FocalRecordFormSheet`.
@MainActor
final class iOSFocalMTableSession: ObservableObject {
    static let appGroupIdentifier = "group.com.focal.app"
    static let ungroupedKey = "__ungrouped__"
    private static let isoFormatter: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime]; return f }()

    @Published private(set) var groups: [iOSFocalTaskGroup] = []
    @Published private(set) var allRows: [iOSFocalTaskRow] = []
    @Published private(set) var summary = iOSFocalProgressSummary()
    @Published private(set) var activeVaultRootURL: URL?
    @Published private(set) var isReady = false
    @Published private(set) var isSyncing = false
    @Published private(set) var lastError: String?
    @Published private(set) var pendingICloudCount = 0
    @Published var activeDetailRowID: RowID?
    @Published var isDetailSheetPresented = false
    @Published private(set) var availableBaselines: [BaselineRecord] = []
    @Published private(set) var activeBaselineID: String?
    @Published private(set) var baselineSummary: FocalBaselineSummarySnapshot?
    @Published private(set) var baselineRowBadges: [RowID: FocalBaselineRowBadge] = [:]

    let recordFormBridge = FocalRecordFormSessionBridge()
    private(set) var activeCoordinator: VaultSyncCoordinator?
    private var iCloudPollTask: Task<Void, Never>?
    private var rawRows: [(id: RowID, rawCells: [ColumnID: String?])] = []
    private var pendingICloudRowIDs: Set<RowID> = []

    /// Builds an App Group–scoped `SidecarLocationPolicy` when `group.com.focal.app` is available.
    static func makeSidecarPolicy() -> SidecarLocationPolicy {
        let groupURL = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupIdentifier)
        return SidecarLocationPolicy.forHost(appIdentifier: FocalMTableIdentifiers.defaultAppIdentifier, appGroupContainerURL: groupURL)
    }

    func attach(vaultRootPath: String?) async {
        guard let raw = Self.nonEmpty(vaultRootPath) else { resetState(); return }
        let nextURL = URL(fileURLWithPath: raw, isDirectory: true).standardizedFileURL
        if activeVaultRootURL == nextURL, activeCoordinator != nil { await refreshOnForeground(); return }
        iCloudPollTask?.cancel(); activeVaultRootURL = nextURL
        isSyncing = true; lastError = nil; defer { isSyncing = false }
        do {
            let policy = Self.makeSidecarPolicy()
            let bootstrap = try FocalMTableSchemaBootstrap.bootstrap(vaultRootURL: nextURL, sidecarPolicy: policy)
            let watermarks = try VaultSyncWatermarkStore(vaultRootURL: nextURL, sidecarPolicy: policy)
            let coordinator = VaultSyncCoordinator(vaultRootURL: nextURL, store: bootstrap.primaryStore, watermarks: watermarks, idIndex: FocalIDPrefixIndex.build(vaultRootURL: nextURL))
            activeCoordinator = coordinator
            _ = try? await coordinator.ingestMarkdownChanges()
            isReady = true
            await reloadFromActiveCoordinator(triggerICloudDownload: true)
        } catch {
            isReady = false; activeCoordinator = nil; lastError = "打开 focal.mtable 失败：\(error.localizedDescription)"
        }
    }

    func refreshOnForeground() async {
        guard let coordinator = activeCoordinator else { return }
        isSyncing = true; defer { isSyncing = false }
        _ = try? await coordinator.ingestMarkdownChanges()
        _ = try? await coordinator.flushPendingToMarkdown()
        await reloadFromActiveCoordinator(triggerICloudDownload: true)
    }

    func setRowStatus(rowID: RowID, to status: TaskStatus) async {
        guard let coordinator = activeCoordinator else { return }
        var updates: [ColumnID: String?] = [FocalMTableColumns.status: status.rawValue]
        if status == .done {
            updates[FocalMTableColumns.progress] = "100"; updates[FocalMTableColumns.doneAt] = Self.isoFormatter.string(from: Date())
        } else {
            if allRows.first(where: { $0.id == rowID })?.progress == 100 { updates[FocalMTableColumns.progress] = "0" }
            updates[FocalMTableColumns.doneAt] = nil
        }
        do {
            _ = try await coordinator.applyMTableEdit(rowID: rowID, updates: updates, writeBackImmediately: true)
            await reloadFromActiveCoordinator(triggerICloudDownload: false)
            FocalHaptics.playStatusChange(to: status)
        } catch { lastError = "更新状态失败：\(error.localizedDescription)" }
    }

    @discardableResult
    func addLightweightTodo(title: String, projectKey: String? = nil) async -> RowID? {
        guard let trimmed = Self.nonEmpty(title), let coordinator = activeCoordinator else { return nil }
        var extra: [ColumnID: String?] = [:]
        if let key = Self.nonEmpty(projectKey), key != Self.ungroupedKey { extra[FocalMTableColumns.projectRef] = key }
        do {
            let newID = try await coordinator.insertLightweightTodo(title: trimmed, status: "todo", extraCells: extra)
            await reloadFromActiveCoordinator(triggerICloudDownload: false); FocalHaptics.play(.softImpact)
            return newID
        } catch { lastError = "新建待办失败：\(error.localizedDescription)"; return nil }
    }

    func openDetail(for rowID: RowID) async {
        guard let coordinator = activeCoordinator else { return }
        activeDetailRowID = rowID; isDetailSheetPresented = true
        await recordFormBridge.attach(rowID: rowID, coordinator: coordinator, profile: .lightList) { [weak self] _, _ in
            await self?.reloadFromActiveCoordinator(triggerICloudDownload: false)
        }
    }

    func visibleGroups(includePrivate: Bool, analyticsFilter: AnalyticsDrilldownFilter? = nil, fallbackReferenceDate: String? = nil) -> [iOSFocalTaskGroup] {
        guard !includePrivate || analyticsFilter != nil else { return groups }
        return groups.compactMap { g in
            let list = g.items.filter { row in
                (includePrivate || !row.isPrivate)
                    && (analyticsFilter?.matches(status: row.status, priority: row.priority, due: row.due, done: row.doneAt, estimatedMinutes: row.estimatedMinutes, actualMinutes: row.actualMinutes, isLeaf: !row.hasChildren, fallbackReferenceDate: fallbackReferenceDate) ?? true)
            }
            guard !list.isEmpty else { return nil }
            let s = Self.computeMetrics(for: list)
            return iOSFocalTaskGroup(id: g.id, title: g.title, items: list, weightedProgressPercent: s.weightedProgressPercent, doneCount: s.doneCount, totalCount: s.totalCount)
        }
    }

    func badge(for rowID: RowID?) -> FocalBaselineRowBadge? { rowID.flatMap { baselineRowBadges[$0] } }

    func selectBaseline(id: String?) { activeBaselineID = id; refreshBaselineSnapshot() }

    private func refreshBaselineSnapshot() {
        guard let rootURL = activeVaultRootURL else { clearBaselineState(); return }
        let baselineCoord = FocalBaselineCoordinator(vaultRootURL: rootURL, sidecarPolicy: Self.makeSidecarPolicy())
        let records = (try? baselineCoord.listBaselines()) ?? []
        availableBaselines = records
        let chosenID = activeBaselineID.flatMap { id in records.contains(where: { $0.id == id }) ? id : nil } ?? records.first(where: \.isPinned)?.id ?? records.first?.id
        activeBaselineID = chosenID
        guard let chosenID, let diff = try? baselineCoord.diffAgainstBaseline(id: chosenID) else { baselineSummary = nil; baselineRowBadges = [:]; return }
        baselineSummary = FocalBaselineSummarySnapshot.from(diff: diff)
        baselineRowBadges = diff.rowBadges
    }

    private func clearBaselineState() {
        availableBaselines = []; activeBaselineID = nil; baselineSummary = nil; baselineRowBadges = [:]
    }

    private func resetState() {
        iCloudPollTask?.cancel(); activeCoordinator = nil; activeVaultRootURL = nil
        rawRows = []; allRows = []; groups = []; summary = iOSFocalProgressSummary()
        pendingICloudRowIDs = []; pendingICloudCount = 0; isReady = false; lastError = nil
        clearBaselineState()
    }

    private func reloadFromActiveCoordinator(triggerICloudDownload: Bool) async {
        guard let coordinator = activeCoordinator, let rootURL = activeVaultRootURL else { return }
        rawRows = LegacyPackageReader.snapshotRows(await coordinator.store.snapshot)
        let idIndex = await coordinator.idIndex
        var nextPending = Set<RowID>()
        for row in rawRows {
            guard let source = Self.nonEmpty(row.rawCells[FocalMTableColumns.sourceMD] ?? nil) else { continue }
            let uid = Self.nonEmpty(row.rawCells[FocalMTableColumns.uid] ?? nil) ?? row.id.rawValue
            if FocalPathResolver.resolve(source, recordID: uid, vaultRootURL: rootURL, idIndex: idIndex, triggerICloudDownload: triggerICloudDownload).isICloudDownloading {
                nextPending.insert(row.id)
            }
        }
        pendingICloudRowIDs = nextPending; pendingICloudCount = nextPending.count
        let projected = Self.buildProjection(rows: rawRows, downloadingIDs: nextPending)
        allRows = projected.rows; groups = projected.groups; summary = projected.summary
        refreshBaselineSnapshot()
        if !nextPending.isEmpty { scheduleICloudPolling() }
    }

    private func scheduleICloudPolling() {
        guard iCloudPollTask == nil else { return }
        iCloudPollTask = Task { @MainActor [weak self] in
            defer { self?.iCloudPollTask = nil }
            for _ in 0..<15 {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard !Task.isCancelled, let self, !self.pendingICloudRowIDs.isEmpty,
                      let coordinator = self.activeCoordinator, let rootURL = self.activeVaultRootURL else { return }
                let idIndex = await coordinator.idIndex
                var didResolve = false
                for row in self.rawRows where self.pendingICloudRowIDs.contains(row.id) {
                    guard let src = Self.nonEmpty(row.rawCells[FocalMTableColumns.sourceMD] ?? nil) else { continue }
                    let uid = Self.nonEmpty(row.rawCells[FocalMTableColumns.uid] ?? nil) ?? row.id.rawValue
                    if case .resolved(let url, _, _) = FocalPathResolver.resolve(src, recordID: uid, vaultRootURL: rootURL, idIndex: idIndex, triggerICloudDownload: false) {
                        _ = try? await coordinator.ingestMarkdown(at: url); didResolve = true
                    }
                }
                guard didResolve else { continue }
                _ = try? await coordinator.flushPendingToMarkdown()
                await self.reloadFromActiveCoordinator(triggerICloudDownload: false)
                if self.isDetailSheetPresented { await self.recordFormBridge.refreshSourceState(reloadBody: true) }
            }
        }
    }

    private static func buildProjection(rows: [(id: RowID, rawCells: [ColumnID: String?])], downloadingIDs: Set<RowID>) -> (rows: [iOSFocalTaskRow], groups: [iOSFocalTaskGroup], summary: iOSFocalProgressSummary) {
        let idMap = Dictionary(uniqueKeysWithValues: rows.flatMap { r in
            [(r.id.rawValue, r.id)] + (nonEmpty(r.rawCells[FocalMTableColumns.uid] ?? nil).map { [($0, r.id)] } ?? [])
        })
        let rowByID = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })
        var children: [RowID: [RowID]] = [:]
        for r in rows {
            if let p = nonEmpty(r.rawCells[FocalMTableColumns.parentID] ?? nil), let pid = idMap[p], pid != r.id { children[pid, default: []].append(r.id) }
        }
        var rolled: [RowID: Double] = [:]; var visiting = Set<RowID>()
        func progressValue(_ id: RowID) -> Double? {
            if let c = rolled[id] { return c }
            guard visiting.insert(id).inserted, let r = rowByID[id] else { return nil }
            defer { visiting.remove(id) }
            let st = (nonEmpty(r.rawCells[FocalMTableColumns.status] ?? nil) ?? "todo").lowercased()
            if let kids = children[id], !kids.isEmpty {
                let pairs = kids.compactMap { k in progressValue(k).map { ($0, positiveWeight(rowByID[k]?.rawCells[FocalMTableColumns.weight] ?? nil)) } }
                let wSum = pairs.reduce(0.0) { $0 + $1.1 }
                if wSum > 0 { let v = pairs.reduce(0.0) { $0 + $1.0 * $1.1 } / wSum; rolled[id] = v; return v }
            }
            if st == "canceled" { return nil }
            let v = st == "done" ? 100.0 : max(0, min(100, Double(nonEmpty(r.rawCells[FocalMTableColumns.progress] ?? nil) ?? "0") ?? 0))
            rolled[id] = v; return v
        }
        let items = rows.map { r -> iOSFocalTaskRow in
            let c = r.rawCells
            let st = TaskStatus(rawValue: (nonEmpty(c[FocalMTableColumns.status] ?? nil) ?? "todo").lowercased()) ?? .todo
            let pri = nonEmpty(c[FocalMTableColumns.priority] ?? nil).flatMap { Priority(rawValue: $0.lowercased()) }
            return iOSFocalTaskRow(
                id: r.id, uid: nonEmpty(c[FocalMTableColumns.uid] ?? nil) ?? r.id.rawValue,
                title: nonEmpty(c[FocalMTableColumns.title] ?? nil) ?? "未命名任务", status: st, priority: pri,
                progress: Int((progressValue(r.id) ?? 0).rounded()), weight: positiveWeight(c[FocalMTableColumns.weight] ?? nil),
                estimatedMinutes: max(0, Int(nonEmpty(c[FocalMTableColumns.estMin] ?? nil) ?? "0") ?? 0),
                actualMinutes: max(0, Int(nonEmpty(c[FocalMTableColumns.actMin] ?? nil) ?? "0") ?? 0),
                due: nonEmpty(c[FocalMTableColumns.due] ?? nil), scheduled: nonEmpty(c[FocalMTableColumns.sched] ?? nil), doneAt: nonEmpty(c[FocalMTableColumns.doneAt] ?? nil),
                projectKey: nonEmpty(c[FocalMTableColumns.projectRef] ?? nil) ?? ungroupedKey,
                sourcePath: nonEmpty(c[FocalMTableColumns.sourceMD] ?? nil),
                isPrivate: ["true", "1", "yes", "y"].contains((nonEmpty(c[FocalMTableColumns.isPrivate] ?? nil) ?? "").lowercased()),
                isICloudDownloading: downloadingIDs.contains(r.id), hasChildren: !(children[r.id] ?? []).isEmpty
            )
        }
        let grouped = Dictionary(grouping: items, by: \.projectKey)
        let keys = grouped.keys.sorted { $0 == ungroupedKey ? false : ($1 == ungroupedKey ? true : $0 < $1) }
        let groups = keys.map { key -> iOSFocalTaskGroup in
            let list = (grouped[key] ?? []).sorted { $0.title < $1.title }; let s = computeMetrics(for: list)
            return iOSFocalTaskGroup(id: key, title: key == ungroupedKey ? "未分组 / 收件箱" : key, items: list, weightedProgressPercent: s.weightedProgressPercent, doneCount: s.doneCount, totalCount: s.totalCount)
        }
        return (items, groups, computeMetrics(for: items))
    }

    static func computeMetrics(for items: [iOSFocalTaskRow]) -> iOSFocalProgressSummary {
        let active = items.filter { $0.status != .canceled }
        let wSum = active.reduce(0.0) { $0 + $1.weight }
        let wProg = wSum > 0 ? active.reduce(0.0) { $0 + Double($1.progress) * $1.weight } / wSum : 0
        return iOSFocalProgressSummary(totalCount: active.count, doneCount: active.filter { $0.status == .done }.count, estimatedMinutes: items.reduce(0) { $0 + $1.estimatedMinutes }, actualMinutes: items.reduce(0) { $0 + $1.actualMinutes }, weightedProgressPercent: Int(wProg.rounded()))
    }

    private static func positiveWeight(_ raw: String?) -> Double { guard let t = nonEmpty(raw), let v = Double(t), v > 0 else { return 1.0 }; return v }
    private static func nonEmpty(_ raw: String?) -> String? { let t = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""; return t.isEmpty ? nil : t }
}
#endif
