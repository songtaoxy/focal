#if os(macOS)
import FocalVaultBridge
import Foundation
import MTableKernel
import MTablePython
import MTableWorkbench

public enum FocalAnalyticsEngine: String, Sendable, Equatable, Codable {
    case python
    case swiftFallback
}

public struct FocalAnalyticsMetricRecord: Sendable, Equatable, Codable {
    public let key: String
    public let scope: String
    public let metric: String
    public let value: Double
    public let payloadJSON: String
    public let updatedAtISO: String

    public init(key: String, scope: String, metric: String, value: Double, payloadJSON: String, updatedAtISO: String) {
        self.key = key; self.scope = scope; self.metric = metric
        self.value = value; self.payloadJSON = payloadJSON; self.updatedAtISO = updatedAtISO
    }
}

public struct FocalAnalyticsRunResult: Sendable, Equatable {
    public let engine: FocalAnalyticsEngine
    public let scriptID: String
    public let metrics: [FocalAnalyticsMetricRecord]
    public let fallbackReason: String?
    public let persistedRowCount: Int
    public let pythonLoadCount: Int
}

private struct ScriptJSONOutput: Decodable {
    struct Item: Decodable {
        let key: String
        let scope: String
        let metric: String
        let value: Double
        let payload: String
    }
    let script: String
    let metrics: [Item]
}

/// macOS-only lazy Python analytics service. Cold-start, menubar, QuickHUD, and scrolling
/// never probe or invoke Python (`pythonLoadCount == 0` until explicit execution).
public actor FocalPythonAnalyticsService {
    public static let milestoneBurndownID = FocalPythonAnalyticsTemplates.milestoneBurndownID
    public static let baselineScopeCreepID = FocalPythonAnalyticsTemplates.baselineScopeCreepID
    public static let effortVarianceID = FocalPythonAnalyticsTemplates.effortVarianceID
    public static let blockedCriticalPathID = FocalPythonAnalyticsTemplates.blockedCriticalPathID
    public static let defaultReadColumns: [ColumnID] = FocalPythonAnalyticsTemplates.defaultReadColumns
    public static let templateSpecs: [FocalAnalyticsTemplateSpec] = FocalPythonAnalyticsTemplates.all

    public private(set) var isPythonEnabled: Bool
    public private(set) var isPythonRuntimeLoaded: Bool = false
    public private(set) var pythonLoadCount: Int = 0
    private var cachedPythonURL: URL?
    private let explicitPythonURL: URL?
    private let probeSystemPython: Bool

    public init(isPythonEnabled: Bool = true, pythonExecutableURL: URL? = nil, probeSystemPython: Bool = true) {
        self.isPythonEnabled = isPythonEnabled
        self.explicitPythonURL = pythonExecutableURL
        self.probeSystemPython = probeSystemPython
    }

    public func setPythonEnabled(_ enabled: Bool) { isPythonEnabled = enabled }

    /// Persists the 4 deterministic pure-stdlib Python templates to `focal.mtable/scripts/` without loading Python.
    @discardableResult
    public func installTemplates(at packageURL: URL, policy: StoragePolicyConfig = .default) throws -> [PackageScriptEntry] {
        let readNames = Self.defaultReadColumns.map(\.rawValue)
        return try Self.templateSpecs.map { spec in
            let data = Data((spec.source + "\n").utf8)
            let entry = PackageScriptEntry(
                id: spec.id, slug: spec.slug, title: spec.title, entryFile: spec.entryFile,
                sha256: SourceCoordinateMapper.sha256Hex(of: data),
                triggerScope: .packageWide, readTables: [FocalMTableIdentifiers.primaryTableID],
                readColumns: readNames, writeColumns: [FocalMTableColumns.statValue.rawValue],
                capabilities: [], allowedDomains: [], timeoutMs: 10_000, previewPolicy: .alwaysPreview
            )
            return try PackageScriptStore.saveScript(entry, sourceData: data, at: packageURL, policy: policy)
        }
    }

    public func runAnalytics(
        packageURL: URL,
        scriptID: String = milestoneBurndownID,
        baselineSnapshot: DatasetSnapshot? = nil,
        hiddenColumns: Set<ColumnID> = [FocalMTableColumns.isPrivate],
        persistToAnalyticsTable: Bool = true,
        policy: StoragePolicyConfig = .default
    ) async throws -> FocalAnalyticsRunResult {
        let catalog = try PackageMultiTableStore.loadCatalog(at: packageURL, policy: policy)
        guard let primaryEntry = catalog.tables.first(where: { $0.isPrimary }) else {
            throw PackageStorageError(.manifestMissing, "Primary table missing in focal.mtable")
        }
        let snapshot = try PackageMultiTableStore.loadTable(entry: primaryEntry, in: packageURL, policy: policy).snapshot
        let allowedSet = Set(Self.defaultReadColumns).subtracting(hiddenColumns)
        _ = PythonColumnarFeedEncoder.encode(
            snapshot: snapshot, requestedColumnIDs: allowedSet,
            allowedColumnIDs: allowedSet, hiddenColumnIDs: hiddenColumns
        )
        let nowISO = ISO8601DateFormatter().string(from: Date())
        let metrics: [FocalAnalyticsMetricRecord]
        let engine: FocalAnalyticsEngine
        var fallbackReason: String?

        if !isPythonEnabled {
            fallbackReason = "python_disabled"
            metrics = Self.computeSwiftFallback(scriptID: scriptID, snapshot: snapshot, baselineSnapshot: baselineSnapshot, updatedAtISO: nowISO)
            engine = .swiftFallback
        } else if let pythonURL = resolvePythonExecutableLazily() {
            do {
                let source = try PackageScriptStore.loadScriptSource(id: scriptID, at: packageURL, verifyDigest: true, policy: policy).data
                pythonLoadCount += 1
                isPythonRuntimeLoaded = true
                let payload = try Self.encodeInputPayload(snapshot: snapshot, baselineSnapshot: baselineSnapshot, allowedColumns: allowedSet)
                let output = try Self.executePythonScript(executable: pythonURL, scriptData: source, stdinData: payload, timeoutSeconds: 10)
                metrics = output.metrics.map { .init(key: $0.key, scope: $0.scope, metric: $0.metric, value: $0.value, payloadJSON: $0.payload, updatedAtISO: nowISO) }
                engine = .python
            } catch {
                fallbackReason = "python_error:\(error.localizedDescription)"
                metrics = Self.computeSwiftFallback(scriptID: scriptID, snapshot: snapshot, baselineSnapshot: baselineSnapshot, updatedAtISO: nowISO)
                engine = .swiftFallback
            }
        } else {
            fallbackReason = "python_unavailable"
            metrics = Self.computeSwiftFallback(scriptID: scriptID, snapshot: snapshot, baselineSnapshot: baselineSnapshot, updatedAtISO: nowISO)
            engine = .swiftFallback
        }

        let persisted = persistToAnalyticsTable ? (try await Self.persistMetrics(metrics, into: packageURL, catalog: catalog, policy: policy)) : 0
        return FocalAnalyticsRunResult(engine: engine, scriptID: scriptID, metrics: metrics, fallbackReason: fallbackReason, persistedRowCount: persisted, pythonLoadCount: pythonLoadCount)
    }

    private func resolvePythonExecutableLazily() -> URL? {
        if let cachedPythonURL { return cachedPythonURL }
        if let explicitPythonURL {
            guard FileManager.default.isExecutableFile(atPath: explicitPythonURL.path) else { return nil }
            cachedPythonURL = explicitPythonURL
            return explicitPythonURL
        }
        guard probeSystemPython else { return nil }
        for path in ["/usr/bin/python3", "/opt/homebrew/bin/python3", "/usr/local/bin/python3"] {
            if FileManager.default.isExecutableFile(atPath: path) {
                let url = URL(fileURLWithPath: path)
                cachedPythonURL = url
                return url
            }
        }
        return nil
    }

    private static func encodeInputPayload(snapshot: DatasetSnapshot, baselineSnapshot: DatasetSnapshot?, allowedColumns: Set<ColumnID>) throws -> Data {
        func rowsJSON(_ snap: DatasetSnapshot) -> [[String: String]] {
            snap.orderedRowIDs.map { rowID in
                var dict: [String: String] = ["_id": rowID.rawValue]
                for col in allowedColumns { dict[col.rawValue] = snap.cell(rowID: rowID, columnID: col)?.losslessText() ?? "" }
                return dict
            }
        }
        var body: [String: Any] = ["rows": rowsJSON(snapshot)]
        if let baselineSnapshot { body["baseline_rows"] = rowsJSON(baselineSnapshot) }
        return try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
    }

    private static func executePythonScript(executable: URL, scriptData: Data, stdinData: Data, timeoutSeconds: TimeInterval) throws -> ScriptJSONOutput {
        guard let scriptText = String(data: scriptData, encoding: .utf8) else {
            throw PythonRuntimeError.invalidProposal(reason: "script not UTF-8")
        }
        let proc = Process()
        proc.executableURL = executable
        proc.arguments = ["-I", "-c", scriptText]
        let inPipe = Pipe(), outPipe = Pipe(), errPipe = Pipe()
        proc.standardInput = inPipe; proc.standardOutput = outPipe; proc.standardError = errPipe
        try proc.run()
        inPipe.fileHandleForWriting.write(stdinData)
        try? inPipe.fileHandleForWriting.close()
        let deadline = DispatchWorkItem { if proc.isRunning { proc.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeoutSeconds, execute: deadline)
        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        deadline.cancel()
        guard proc.terminationStatus == 0 else {
            let errText = PythonIPCFrameCodec.capLogOutput(errData, limits: .singleRowDefault)
            throw PythonRuntimeError.invalidProposal(reason: "exit \(proc.terminationStatus): \(errText)")
        }
        return try JSONDecoder().decode(ScriptJSONOutput.self, from: outData)
    }

    /// Pure-Swift fallback powered by `MTableWorkbench` `ChartProjectionBuilder` (M14).
    public static func computeSwiftFallback(
        scriptID: String, snapshot: DatasetSnapshot, baselineSnapshot: DatasetSnapshot? = nil, updatedAtISO: String
    ) -> [FocalAnalyticsMetricRecord] {
        let view = MultiViewConfig(id: ViewID("view_analytics_fallback"), datasetID: snapshot.token.datasetID, name: "Fallback", kind: .chart, visibleColumnIDs: snapshot.schema.columns.map(\.id))
        let statusProj = ChartProjectionBuilder.build(view: view, snapshot: snapshot, config: ChartViewConfig(kind: .bar, dimensionColumnID: FocalMTableColumns.status, aggregation: .count))
        let total = statusProj.totalMatchedRows
        let done = statusProj.series.first { $0.bucketKey.lowercased() == "done" || $0.bucketKey.lowercased() == "completed" }?.recordCount ?? 0
        let blocked = statusProj.series.first { $0.bucketKey.lowercased() == "blocked" }?.recordCount ?? 0
        switch scriptID {
        case baselineScopeCreepID:
            let baseCount = baselineSnapshot?.rowCount ?? total
            let net = total - baseCount
            let pct = baseCount > 0 ? (Double(net) / Double(baseCount) * 100.0) : 0.0
            return [.init(key: "scope.creep_pct", scope: "global", metric: "scope_creep_pct", value: pct, payloadJSON: "{\"fallback\":\"chart_m14\",\"baseline_count\":\(baseCount),\"current_count\":\(total)}", updatedAtISO: updatedAtISO)]
        case effortVarianceID:
            let est = ChartProjectionBuilder.build(view: view, snapshot: snapshot, config: ChartViewConfig(kind: .summaryMetric, dimensionColumnID: FocalMTableColumns.status, measureColumnID: FocalMTableColumns.estMin, aggregation: .sum)).summaryValue ?? 0
            let act = ChartProjectionBuilder.build(view: view, snapshot: snapshot, config: ChartViewConfig(kind: .summaryMetric, dimensionColumnID: FocalMTableColumns.status, measureColumnID: FocalMTableColumns.actMin, aggregation: .sum)).summaryValue ?? 0
            return [
                .init(key: "effort.est_min", scope: "global", metric: "est_minutes", value: est, payloadJSON: "{\"fallback\":\"chart_m14\"}", updatedAtISO: updatedAtISO),
                .init(key: "effort.act_min", scope: "global", metric: "act_minutes", value: act, payloadJSON: "{\"fallback\":\"chart_m14\"}", updatedAtISO: updatedAtISO),
                .init(key: "effort.variance_min", scope: "global", metric: "variance_minutes", value: act - est, payloadJSON: "{\"fallback\":\"chart_m14\"}", updatedAtISO: updatedAtISO)
            ]
        case blockedCriticalPathID:
            let ratio = total > 0 ? (Double(blocked) / Double(total) * 100.0) : 0.0
            return [
                .init(key: "critical.blocked_count", scope: "global", metric: "blocked_count", value: Double(blocked), payloadJSON: "{\"fallback\":\"chart_m14\"}", updatedAtISO: updatedAtISO),
                .init(key: "critical.blocked_ratio_pct", scope: "global", metric: "blocked_ratio_pct", value: ratio, payloadJSON: "{\"fallback\":\"chart_m14\"}", updatedAtISO: updatedAtISO)
            ]
        default:
            let pct = total > 0 ? (Double(done) / Double(total) * 100.0) : 0.0
            return [
                .init(key: "burndown.total", scope: "global", metric: "total_tasks", value: Double(total), payloadJSON: "{\"fallback\":\"chart_m14\"}", updatedAtISO: updatedAtISO),
                .init(key: "burndown.done", scope: "global", metric: "done_tasks", value: Double(done), payloadJSON: "{\"fallback\":\"chart_m14\"}", updatedAtISO: updatedAtISO),
                .init(key: "burndown.remaining", scope: "global", metric: "remaining_tasks", value: Double(total - done), payloadJSON: "{\"fallback\":\"chart_m14\"}", updatedAtISO: updatedAtISO),
                .init(key: "burndown.completion_pct", scope: "global", metric: "completion_pct", value: pct, payloadJSON: "{\"fallback\":\"chart_m14\"}", updatedAtISO: updatedAtISO)
            ]
        }
    }

    private static func persistMetrics(_ metrics: [FocalAnalyticsMetricRecord], into packageURL: URL, catalog: PackageMultiTableCatalog, policy: StoragePolicyConfig) async throws -> Int {
        guard !metrics.isEmpty, let entry = catalog.tables.first(where: { $0.id == FocalMTableIdentifiers.analyticsTableID }) else { return 0 }
        let tableURL = try PackageMultiTableStore.tableURL(for: entry, in: packageURL)
        let store = try PackageStore.open(at: tableURL, policy: policy)
        let currentSnapshot = await store.snapshot
        let existing = Dictionary(uniqueKeysWithValues: currentSnapshot.orderedRowIDs.compactMap { rowID -> (String, RowID)? in
            guard let key = currentSnapshot.cell(rowID: rowID, columnID: FocalMTableColumns.statKey)?.losslessText(), !key.isEmpty else { return nil }
            return (key, rowID)
        })
        var ops: [WALOperation] = []
        for m in metrics {
            let cells: [ColumnID: String?] = [
                FocalMTableColumns.statKey: m.key, FocalMTableColumns.statScope: m.scope,
                FocalMTableColumns.statMetric: m.metric, FocalMTableColumns.statValue: String(m.value),
                FocalMTableColumns.statPayload: m.payloadJSON, FocalMTableColumns.statUpdated: m.updatedAtISO
            ]
            if let rowID = existing[m.key] {
                for (col, val) in cells { ops.append(.updateCell(rowID: rowID, columnID: col, rawValue: val)) }
            } else {
                ops.append(.insertRow(rowID: RowID("stat_\(m.key)"), rawCells: cells, atIndex: nil))
            }
        }
        _ = try await store.appendBatchAndCommit(operations: ops)
        return metrics.count
    }
}
#endif
