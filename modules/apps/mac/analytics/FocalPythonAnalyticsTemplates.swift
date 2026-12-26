#if os(macOS)
import FocalVaultBridge
import Foundation
import MTableKernel

public struct FocalAnalyticsTemplateSpec: Sendable, Equatable {
    public let id: String
    public let slug: String
    public let title: String
    public let fileName: String
    public let source: String

    public var entryFile: String { "\(PackageScriptIndex.scriptsDirectoryName)/\(fileName)" }
}

/// Pure-stdlib deterministic Python analytics script templates persisted to `focal.mtable/scripts/`.
public enum FocalPythonAnalyticsTemplates {
    public static let milestoneBurndownID = "focal_milestone_burndown"
    public static let baselineScopeCreepID = "focal_baseline_scope_creep"
    public static let effortVarianceID = "focal_effort_variance"
    public static let blockedCriticalPathID = "focal_blocked_critical_path"

    public static let defaultReadColumns: [ColumnID] = [
        FocalMTableColumns.uid, FocalMTableColumns.title, FocalMTableColumns.parentID,
        FocalMTableColumns.projectRef, FocalMTableColumns.status, FocalMTableColumns.priority,
        FocalMTableColumns.progress, FocalMTableColumns.weight, FocalMTableColumns.due,
        FocalMTableColumns.doneAt, FocalMTableColumns.estMin, FocalMTableColumns.actMin
    ]

    public static let all: [FocalAnalyticsTemplateSpec] = [
        .init(id: milestoneBurndownID, slug: "milestone_burndown", title: "里程碑燃尽统计", fileName: "milestone_burndown.py", source: """
        import collections, json, sys
        rows = json.load(sys.stdin).get("rows", [])
        total = len(rows)
        done = sum(1 for r in rows if (r.get("col_status") or "").lower() in ("done", "completed"))
        rem = total - done
        pct = round((done / total * 100.0), 2) if total else 0.0
        by_due = dict(sorted(collections.Counter(r.get("col_due") or "none" for r in rows).items()))
        metrics = [
            {"key": "burndown.total", "scope": "global", "metric": "total_tasks", "value": float(total), "payload": json.dumps(by_due, sort_keys=True)},
            {"key": "burndown.done", "scope": "global", "metric": "done_tasks", "value": float(done), "payload": "{}"},
            {"key": "burndown.remaining", "scope": "global", "metric": "remaining_tasks", "value": float(rem), "payload": "{}"},
            {"key": "burndown.completion_pct", "scope": "global", "metric": "completion_pct", "value": pct, "payload": "{}"},
        ]
        print(json.dumps({"script": "milestone_burndown", "metrics": metrics}, sort_keys=True))
        """),
        .init(id: baselineScopeCreepID, slug: "baseline_scope_creep", title: "基线范围蔓延对比", fileName: "baseline_scope_creep.py", source: """
        import json, sys
        data = json.load(sys.stdin)
        cur = {r.get("col_uid") or r.get("_id"): r for r in data.get("rows", [])}
        base = {r.get("col_uid") or r.get("_id"): r for r in data.get("baseline_rows", data.get("rows", []))}
        added = len(set(cur) - set(base))
        removed = len(set(base) - set(cur))
        net = added - removed
        creep_pct = round((net / len(base) * 100.0), 2) if base else (100.0 if added else 0.0)
        metrics = [
            {"key": "scope.added", "scope": "global", "metric": "scope_added", "value": float(added), "payload": "{}"},
            {"key": "scope.removed", "scope": "global", "metric": "scope_removed", "value": float(removed), "payload": "{}"},
            {"key": "scope.creep_pct", "scope": "global", "metric": "scope_creep_pct", "value": creep_pct, "payload": json.dumps({"baseline_count": len(base), "current_count": len(cur)}, sort_keys=True)},
        ]
        print(json.dumps({"script": "baseline_scope_creep", "metrics": metrics}, sort_keys=True))
        """),
        .init(id: effortVarianceID, slug: "effort_variance", title: "预估与实际工时偏差", fileName: "effort_variance.py", source: """
        import json, sys
        def num(v):
            try: return float(v) if v not in (None, "") else 0.0
            except Exception: return 0.0
        rows = json.load(sys.stdin).get("rows", [])
        est = round(sum(num(r.get("col_est_min")) for r in rows), 2)
        act = round(sum(num(r.get("col_act_min")) for r in rows), 2)
        var = round(act - est, 2)
        over = sum(1 for r in rows if num(r.get("col_act_min")) > num(r.get("col_est_min")) and num(r.get("col_est_min")) > 0)
        pct = round((var / est * 100.0), 2) if est > 0 else 0.0
        metrics = [
            {"key": "effort.est_min", "scope": "global", "metric": "est_minutes", "value": est, "payload": "{}"},
            {"key": "effort.act_min", "scope": "global", "metric": "act_minutes", "value": act, "payload": "{}"},
            {"key": "effort.variance_min", "scope": "global", "metric": "variance_minutes", "value": var, "payload": json.dumps({"overrun_count": over, "variance_pct": pct}, sort_keys=True)},
        ]
        print(json.dumps({"script": "effort_variance", "metrics": metrics}, sort_keys=True))
        """),
        .init(id: blockedCriticalPathID, slug: "blocked_critical_path", title: "阻塞与关键路径分析", fileName: "blocked_critical_path.py", source: """
        import json, sys
        rows = json.load(sys.stdin).get("rows", [])
        parent_map = {r.get("col_uid") or r.get("_id"): r.get("parent_id") for r in rows if (r.get("col_uid") or r.get("_id"))}
        blocked = [r.get("col_uid") or r.get("_id") for r in rows if (r.get("col_status") or "").lower() == "blocked"]
        def depth(k):
            d, seen = 0, set()
            while k and k not in seen and parent_map.get(k):
                seen.add(k); k = parent_map.get(k); d += 1
            return d
        max_depth = max((depth(k) for k in parent_map), default=0)
        ratio = round((len(blocked) / len(rows) * 100.0), 2) if rows else 0.0
        metrics = [
            {"key": "critical.blocked_count", "scope": "global", "metric": "blocked_count", "value": float(len(blocked)), "payload": json.dumps({"blocked_ids": sorted(x for x in blocked if x)}, sort_keys=True)},
            {"key": "critical.blocked_ratio_pct", "scope": "global", "metric": "blocked_ratio_pct", "value": ratio, "payload": "{}"},
            {"key": "critical.max_chain_depth", "scope": "global", "metric": "max_chain_depth", "value": float(max_depth), "payload": "{}"},
        ]
        print(json.dumps({"script": "blocked_critical_path", "metrics": metrics}, sort_keys=True))
        """)
    ]
}
#endif
