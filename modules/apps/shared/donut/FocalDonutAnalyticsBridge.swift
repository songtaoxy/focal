import CryptoKit
import FocalCore
import FocalVaultBridge
import Foundation
import MTableKernel
#if canImport(MTableAutomation) && canImport(MTableWorkbench)
import MTableAutomation
import MTableWorkbench
#endif

/// Snapshot produced after physically dropping all private/circuit-breaker-tripped rows.
public struct FocalFilteredAnalyticsSnapshot: Sendable {
    public let sanitizedSnapshot: DatasetSnapshot
    public let excludedPrivateRowCount: Int
    public let allowedRowCount: Int
    public let redactedSummary: String

    public init(sanitizedSnapshot: DatasetSnapshot, excludedPrivateRowCount: Int, allowedRowCount: Int) {
        self.sanitizedSnapshot = sanitizedSnapshot
        self.excludedPrivateRowCount = excludedPrivateRowCount
        self.allowedRowCount = allowedRowCount
        self.redactedSummary = "allowed=\(allowedRowCount), excluded_private=\(excludedPrivateRowCount)"
    }
}

public struct FocalDonutMetricWriteProposal: Sendable, Equatable {
    public let metricKey: String
    public let scope: String
    public let metric: String
    public let value: Double
    public let payloadJSON: String
    public let updatedAtISO: String

    public init(metricKey: String, scope: String, metric: String, value: Double, payloadJSON: String, updatedAtISO: String) {
        self.metricKey = metricKey; self.scope = scope; self.metric = metric
        self.value = value; self.payloadJSON = payloadJSON; self.updatedAtISO = updatedAtISO
    }
}

public struct FocalDonutAnalyticsPreview: Sendable, Equatable {
    public let planID: UUID
    public let transactionID: UUID
    public let isValid: Bool
    public let requiresConfirmation: Bool
    public let affectedRowCount: Int
    public let affectedCellCount: Int
    public let excludedPrivateRowCount: Int
    public let validationErrors: [String]
    public let outboundDigest: String
}

public enum FocalDonutAnalyticsExecutionStatus: String, Sendable, Equatable {
    case executed, deduplicated, cancelled, disabled, readOnly, unavailable
}

public struct FocalDonutAnalyticsExecutionOutcome: Sendable, Equatable {
    public let status: FocalDonutAnalyticsExecutionStatus
    public let canUndo: Bool
    public let newRevision: UInt64?
    public let auditSummary: String
}

/// Shared Donut analytics privacy bridge.
/// Physically drops `col_private == true` (and `PrivacyCircuitBreaker`-tripped) rows before any outbound
/// planning, and gates writebacks through `MTableAutomation` approval & single-step undo when available.
public actor FocalDonutAnalyticsBridge {
    public static let sensitiveColumns: Set<ColumnID> = [
        FocalMTableColumns.isPrivate, FocalMTableColumns.phone,
        FocalMTableColumns.email, FocalMTableColumns.geo
    ]

    public static let analyticsWriteColumns: Set<ColumnID> = [
        FocalMTableColumns.statKey, FocalMTableColumns.statScope,
        FocalMTableColumns.statMetric, FocalMTableColumns.statValue,
        FocalMTableColumns.statPayload, FocalMTableColumns.statUpdated
    ]

    private let circuitBreaker: PrivacyCircuitBreaker

    #if canImport(MTableAutomation) && canImport(MTableWorkbench)
    private let toggle: AutomationToggle
    private let executor: AutomationPlanExecutor
    #endif

    public init(
        circuitBreaker: PrivacyCircuitBreaker = PrivacyCircuitBreaker(),
        automationEnabled: Bool = true
    ) {
        self.circuitBreaker = circuitBreaker
        #if canImport(MTableAutomation) && canImport(MTableWorkbench)
        let mode: AutomationServiceMode = automationEnabled ? .deterministicStub : .offlineDisabled
        let toggle = AutomationToggle(initialMode: mode)
        self.toggle = toggle
        self.executor = AutomationPlanExecutor(toggle: toggle)
        #endif
    }

    /// Physically removes every row marked `col_private == true` or flagged by `PrivacyCircuitBreaker`.
    /// Sensitive PII columns (`phone`, `email`, `geo`) are also nulled out on retained rows.
    public func filterOutPrivateRows(from snapshot: DatasetSnapshot) -> FocalFilteredAnalyticsSnapshot {
        var keptRows: [(id: RowID, rawCells: [ColumnID: String?])] = []
        var excludedCount = 0

        for rowID in snapshot.orderedRowIDs {
            let privateRaw = snapshot.cell(rowID: rowID, columnID: FocalMTableColumns.isPrivate)?.losslessText() ?? ""
            let isPrivateFlag = Self.isTruthy(privateRaw)
            let titleText = snapshot.cell(rowID: rowID, columnID: FocalMTableColumns.title)?.losslessText() ?? ""
            do {
                try circuitBreaker.ensureAllowed(text: titleText, tags: [], isPrivate: isPrivateFlag)
            } catch {
                excludedCount += 1
                continue
            }

            var rowCells: [ColumnID: String?] = [:]
            for col in snapshot.schema.columns {
                if Self.sensitiveColumns.contains(col.id) {
                    rowCells[col.id] = nil
                } else {
                    rowCells[col.id] = snapshot.cell(rowID: rowID, columnID: col.id)?.raw
                }
            }
            keptRows.append((id: rowID, rawCells: rowCells))
        }

        let base = BaseArenaSnapshot(datasetID: snapshot.token.datasetID, generation: snapshot.token.revision, schema: snapshot.schema, rows: keptRows)
        return FocalFilteredAnalyticsSnapshot(sanitizedSnapshot: DatasetSnapshot(base: base, schema: snapshot.schema), excludedPrivateRowCount: excludedCount, allowedRowCount: keptRows.count)
    }

    /// Validates outbound text/tags/privacy flag directly against `FocalCore.PrivacyCircuitBreaker`.
    public func ensureOutboundAllowed(text: String, tags: [String] = [], isPrivate: Bool = false) throws {
        try circuitBreaker.ensureAllowed(text: text, tags: tags, isPrivate: isPrivate)
    }

    private static func isTruthy(_ raw: String) -> Bool {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "true", "1", "yes", "y", "checked", "on": return true
        default: return false
        }
    }

    #if canImport(MTableAutomation) && canImport(MTableWorkbench)
    public func setAutomationEnabled(_ enabled: Bool) async {
        await toggle.setMode(enabled ? .deterministicStub : .offlineDisabled)
    }

    /// Builds a guardrailed `AutomationPlan` and redacted preview report after physically dropping private rows.
    /// Does NOT mutate `analyticsSession`; callers must invoke `approveAndExecute(...)` after user confirmation.
    public func prepareMetricWriteProposal(
        metrics: [FocalDonutMetricWriteProposal],
        sourceSnapshot: DatasetSnapshot,
        analyticsSession: MTableWorkbenchSession
    ) async throws -> (plan: AutomationPlan, preview: FocalDonutAnalyticsPreview, policy: FieldAuthorizationPolicy) {
        let filtered = filterOutPrivateRows(from: sourceSnapshot)
        for m in metrics {
            try circuitBreaker.ensureAllowed(text: m.payloadJSON, tags: [], isPrivate: false)
        }

        let analyticsSnap = await analyticsSession.currentSnapshot()
        var existingByKey: [String: RowID] = [:]
        for rowID in analyticsSnap.orderedRowIDs {
            if let key = analyticsSnap.cell(rowID: rowID, columnID: FocalMTableColumns.statKey)?.losslessText(), !key.isEmpty {
                existingByKey[key] = rowID
            }
        }

        var cellWrites: [AutomationCellWrite] = []
        var statsSummary: [String: String] = ["excluded_private": String(filtered.excludedPrivateRowCount)]
        var affectedRows = Set<RowID>()
        for m in metrics {
            statsSummary[m.metricKey] = String(m.value)
            guard let rowID = existingByKey[m.metricKey] else { continue }
            affectedRows.insert(rowID)
            cellWrites.append(.init(rowID: rowID, columnID: FocalMTableColumns.statValue, value: String(m.value)))
            cellWrites.append(.init(rowID: rowID, columnID: FocalMTableColumns.statPayload, value: m.payloadJSON))
            cellWrites.append(.init(rowID: rowID, columnID: FocalMTableColumns.statUpdated, value: m.updatedAtISO))
        }

        let policy = FieldAuthorizationPolicy(
            allowedColumnIDs: Self.analyticsWriteColumns,
            hiddenColumnIDs: Self.sensitiveColumns,
            allowedOperations: [.summarizeStats, .fillCells]
        )

        var steps: [AutomationPlanStep] = [
            AutomationPlanStep(
                stepIndex: 0, operation: .summarizeStats,
                rationale: "Redacted analytics summary (\(filtered.redactedSummary))",
                targetColumnIDs: [FocalMTableColumns.statValue],
                statsMetrics: statsSummary
            )
        ]
        if !cellWrites.isEmpty {
            steps.append(
                AutomationPlanStep(
                    stepIndex: 1, operation: .fillCells,
                    rationale: "Persist approved analytics metrics into tbl_analytics",
                    targetColumnIDs: [FocalMTableColumns.statValue, FocalMTableColumns.statPayload, FocalMTableColumns.statUpdated],
                    targetRowIDs: affectedRows.sorted { $0.rawValue < $1.rawValue },
                    cellWrites: cellWrites
                )
            )
        }

        let digestInput = statsSummary.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "&")
        let digest = SHA256.hash(data: Data(digestInput.utf8)).map { String(format: "%02x", $0) }.joined()
        let scope = AutomationImpactScope(
            affectedRowCount: affectedRows.count,
            affectedCellCount: cellWrites.count,
            affectedColumnIDs: cellWrites.isEmpty ? [FocalMTableColumns.statValue] : [FocalMTableColumns.statValue, FocalMTableColumns.statPayload, FocalMTableColumns.statUpdated],
            affectedViewCount: 0,
            createsTable: false,
            summaryText: filtered.redactedSummary
        )
        let plan = AutomationPlan(
            planID: UUID(), transactionID: UUID(),
            baseVersionToken: analyticsSnap.token, steps: steps,
            impactScope: scope, createdAt: Date(), outboundDigest: digest
        )
        let report = await executor.preview(plan: plan, session: analyticsSession, policy: policy, timestamp: Date())
        let preview = FocalDonutAnalyticsPreview(
            planID: report.planID, transactionID: report.transactionID, isValid: report.isValid,
            requiresConfirmation: report.requiresConfirmation, affectedRowCount: report.impactScope.affectedRowCount,
            affectedCellCount: report.impactScope.affectedCellCount, excludedPrivateRowCount: filtered.excludedPrivateRowCount,
            validationErrors: report.validationErrors, outboundDigest: report.outboundDigest
        )
        return (plan, preview, policy)
    }

    public func approveAndExecute(
        plan: AutomationPlan,
        policy: FieldAuthorizationPolicy,
        on analyticsSession: MTableWorkbenchSession
    ) async throws -> FocalDonutAnalyticsExecutionOutcome {
        let result = try await executor.execute(plan: plan, session: analyticsSession, policy: policy, timestamp: Date())
        let mapped: FocalDonutAnalyticsExecutionStatus
        switch result.status {
        case .executed: mapped = .executed
        case .deduplicated: mapped = .deduplicated
        case .cancelled: mapped = .cancelled
        case .disabled: mapped = .disabled
        case .readOnly: mapped = .readOnly
        }
        return FocalDonutAnalyticsExecutionOutcome(
            status: mapped, canUndo: result.canUndo, newRevision: result.newRevision,
            auditSummary: "status=\(mapped.rawValue), digest=\(plan.outboundDigest.prefix(12))"
        )
    }

    public func undoLastExecution(on analyticsSession: MTableWorkbenchSession) async -> (applied: Bool, newRevision: UInt64?) {
        let undo = await executor.undoLastExecution(on: analyticsSession, timestamp: Date())
        switch undo {
        case .applied(let rev, _): return (true, rev)
        default: return (false, nil)
        }
    }

    public func exportedAuditJSON(prettyPrinted: Bool = true) async throws -> Data {
        try await executor.exportedAuditJSON(prettyPrinted: prettyPrinted)
    }
    #endif
}
