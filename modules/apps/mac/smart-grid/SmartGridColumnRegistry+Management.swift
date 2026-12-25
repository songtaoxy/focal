#if os(macOS)
import CoreGraphics
import Foundation
import FocalCore
import FocalDesign

extension SmartGridColumnRegistry {
    /// Exposes the full ordered set of YAML v2 management column keys for column pickers and validation.
    static let managementColumnKeys: [String] = [
        "code", "type", "subtype", "progress", "progress_mode", "weight",
        "start", "actual_start", "rem", "owner", "members", "reporter",
        "reviewer", "watchers", "milestone", "summary", "remark",
        "depends_on", "blocked_reason", "risk", "source", "external_ref",
    ]

    /// Resolves column metadata for the 22 YAML v2 management fields (case-insensitive with camelCase aliases).
    static func managementPreset(for normalizedKey: String) -> ColumnPreset? {
        switch normalizedKey {
        case "code":
            return ("编号", .management("code"), 92, 64, 150, false, true, false)
        case "type":
            return ("类型", .management("type"), 76, 56, 120, false, true, false)
        case "subtype":
            return ("子类型", .management("subtype"), 88, 64, 160, false, true, false)
        case "progress":
            return ("进度", .management("progress"), 68, 52, 100, true, true, false)
        case "progress_mode", "progressmode":
            return ("进度模式", .management("progress_mode"), 76, 60, 120, false, true, false)
        case "weight":
            return ("权重", .management("weight"), 64, 48, 96, true, true, false)
        case "start":
            return ("开始", .management("start"), 96, 80, 140, true, true, false)
        case "actual_start", "actualstart":
            return ("实际开始", .management("actual_start"), 96, 80, 140, true, true, false)
        case "rem", "remaining":
            return ("剩余", .management("rem"), 70, 56, 110, true, true, false)
        case "owner":
            return ("负责人", .management("owner"), 88, 64, 160, false, true, false)
        case "members":
            return ("成员", .management("members"), 132, 84, 260, false, true, false)
        case "reporter":
            return ("报告人", .management("reporter"), 88, 64, 160, false, true, false)
        case "reviewer":
            return ("评审人", .management("reviewer"), 112, 76, 220, false, true, false)
        case "watchers":
            return ("关注人", .management("watchers"), 112, 76, 220, false, true, false)
        case "milestone":
            return ("里程碑", .management("milestone"), 112, 76, 220, false, true, false)
        case "summary":
            return ("摘要", .management("summary"), 180, 110, 420, false, true, false)
        case "remark":
            return ("备注", .management("remark"), 160, 100, 380, false, true, false)
        case "depends_on", "dependson":
            return ("依赖", .management("depends_on"), 120, 80, 260, false, true, false)
        case "blocked_reason", "blockedreason":
            return ("阻塞原因", .management("blocked_reason"), 150, 96, 320, false, true, false)
        case "risk":
            return ("风险", .management("risk"), 68, 52, 110, false, true, false)
        case "source":
            return ("来源", .management("source"), 96, 68, 180, false, true, false)
        case "external_ref", "externalref":
            return ("外部引用", .management("external_ref"), 120, 80, 240, false, true, false)
        default:
            return nil
        }
    }

    /// Formats a YAML v2 management field for plain recycled SmartGrid text/numeric cells.
    static func managementDisplayText(for task: TaskNode, key: String) -> String {
        guard let mgmt = task.meta.management else { return "—" }
        switch key {
        case "code": return nonEmpty(mgmt.code)
        case "type": return mgmt.type?.rawValue ?? "—"
        case "subtype": return nonEmpty(mgmt.subtype)
        case "progress": return mgmt.progress.map { "\($0)%" } ?? "—"
        case "progress_mode": return mgmt.progressMode?.rawValue ?? "—"
        case "weight": return mgmt.weight.map { Self.formatWeight($0) } ?? "—"
        case "start": return nonEmpty(mgmt.start)
        case "actual_start": return nonEmpty(mgmt.actualStart)
        case "rem": return mgmt.remainingMinutes.map(FocalDurationFormatter.format(minutes:)) ?? "—"
        case "owner": return nonEmpty(mgmt.owner)
        case "members": return joinList(mgmt.members)
        case "reporter": return nonEmpty(mgmt.reporter)
        case "reviewer": return joinList(mgmt.reviewer)
        case "watchers": return joinList(mgmt.watchers)
        case "milestone": return nonEmpty(mgmt.milestone)
        case "summary": return nonEmpty(mgmt.summary)
        case "remark": return nonEmpty(mgmt.remark)
        case "depends_on": return joinList(mgmt.dependsOn.map(\.markdownToken))
        case "blocked_reason": return nonEmpty(mgmt.blockedReason)
        case "risk": return mgmt.risk?.rawValue ?? "—"
        case "source": return nonEmpty(mgmt.source)
        case "external_ref": return nonEmpty(mgmt.externalRef)
        default: return "—"
        }
    }

    private nonisolated static func nonEmpty(_ value: String?) -> String {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else { return "—" }
        return trimmed
    }

    private nonisolated static func joinList(_ values: [String]) -> String {
        let cleaned = values
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return cleaned.isEmpty ? "—" : cleaned.joined(separator: ", ")
    }

    private nonisolated static func formatWeight(_ value: Double) -> String {
        guard value.isFinite else { return "—" }
        if value.rounded() == value && value >= 0 && value < 1e9 {
            return String(Int(value))
        }
        return String(format: "%.2f", value)
            .replacingOccurrences(of: #"\.?0+$"#, with: "", options: .regularExpression)
    }
}
#endif
