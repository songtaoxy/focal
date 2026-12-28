import FocalVaultBridge
import Foundation
import MTableFormUI
import MTableKernel

/// Shared column-visibility profile mapped directly to `focal.mtable` preset views.
enum FocalRecordFormProfile: String, CaseIterable, Identifiable, Sendable {
    case lightList
    case projectEng

    var id: String { rawValue }
    var viewID: ViewID { self == .lightList ? FocalMTableIdentifiers.lightListViewID : FocalMTableIdentifiers.projectEngineeringViewID }
    var title: String { self == .lightList ? "轻量" : "工程" }
    var systemImage: String { self == .lightList ? "checklist" : "tablecells" }
    var visibleColumnIDs: [ColumnID] { self == .lightList ? FocalMTableColumns.lightListOrder : FocalMTableColumns.projectEngineeringOrder }

    var visibleColumns: [ColumnDefinition] {
        let lookup = Dictionary(uniqueKeysWithValues: FocalMTableSchemaBootstrap.tasksSchema.columns.map { ($0.id, $0) })
        return visibleColumnIDs.compactMap { lookup[$0] }
    }
}

/// Five-state task lifecycle options aligned with `FocalMTableSchemaBootstrap.tasksSchema`.
enum FocalRecordFormStatusOption: String, CaseIterable, Identifiable, Sendable {
    case todo, doing, blocked, done, canceled

    var id: String { rawValue }

    var label: String {
        switch self {
        case .todo: return "待办"
        case .doing: return "进行中"
        case .blocked: return "阻塞"
        case .done: return "已完成"
        case .canceled: return "已取消"
        }
    }

    var systemImage: String {
        switch self {
        case .todo: return "circle"
        case .doing: return "play.circle.fill"
        case .blocked: return "exclamationmark.octagon.fill"
        case .done: return "checkmark.circle.fill"
        case .canceled: return "xmark.circle.fill"
        }
    }

    static func resolve(_ raw: String?) -> FocalRecordFormStatusOption {
        let key = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        return FocalRecordFormStatusOption(rawValue: key) ?? .todo
    }
}

/// Resolution state for a record's backing `.md` body file in the bottom `VellumLite` slot.
enum FocalRecordFormSourceState: Equatable, Sendable {
    case headless
    case ready(url: URL, matchedBy: FocalPathMatchStrategy)
    case icloudDownloading(expectedURL: URL, placeholderURL: URL)
    case missing(expectedURL: URL)
    case rejectedPathEscape(rawPath: String)

    static func from(_ result: FocalPathResolutionResult) -> FocalRecordFormSourceState {
        switch result {
        case .empty: return .headless
        case .resolved(let url, let strategy, _): return .ready(url: url, matchedBy: strategy)
        case .icloudDownloading(let expected, let placeholder): return .icloudDownloading(expectedURL: expected, placeholderURL: placeholder)
        case .missing(let expected): return .missing(expectedURL: expected)
        case .rejectedPathEscape(let raw): return .rejectedPathEscape(rawPath: raw)
        }
    }

    var isICloudDownloading: Bool {
        if case .icloudDownloading = self { return true }
        return false
    }

    var resolvedURL: URL? {
        if case .ready(let url, _) = self { return url }
        return nil
    }

    var canEditBody: Bool { resolvedURL != nil }

    var fileNameHint: String {
        switch self {
        case .headless: return "尚未关联原文"
        case .ready(let url, _), .icloudDownloading(let url, _), .missing(let url): return url.lastPathComponent
        case .rejectedPathEscape(let raw): return raw
        }
    }
}

/// Cross-platform entity action resolution outcome (zero AppKit/UIKit dependency).
enum FocalRecordFormResolvedAction: Equatable, Sendable {
    case openURL(URL)
    case openFile(URL)
    case revealFile(URL)
    case copy(String)
    case icloudPending(URL)
    case unavailable(String)
}

enum FocalRecordFormEntityActionHelper {
    static func resolve(
        _ action: MTableFormEntityAction,
        recordID: String?,
        vaultRootURL: URL?
    ) -> FocalRecordFormResolvedAction {
        switch action {
        case .copyValue(let text):
            return .copy(text)
        case .openFilePath(let fileValue):
            return resolveFilePath(fileValue, recordID: recordID, vaultRootURL: vaultRootURL, asReveal: false)
        case .revealFilePath(let fileValue):
            return resolveFilePath(fileValue, recordID: recordID, vaultRootURL: vaultRootURL, asReveal: true)
        case .callPhone, .messagePhone, .composeEmail, .openURL, .openGeoLocation:
            guard let url = MTableFormEntityActionRouter.systemURL(for: action) else {
                return .unavailable("无法生成系统动作链接")
            }
            return .openURL(url)
        }
    }

    private static func resolveFilePath(
        _ fileValue: MTableFilePathValue,
        recordID: String?,
        vaultRootURL: URL?,
        asReveal: Bool
    ) -> FocalRecordFormResolvedAction {
        guard let vaultRootURL else {
            let rawURL = URL(fileURLWithPath: fileValue.path)
            return asReveal ? .revealFile(rawURL) : .openFile(rawURL)
        }
        switch FocalPathResolver.resolve(fileValue.path, recordID: recordID, vaultRootURL: vaultRootURL) {
        case .resolved(let url, _, _): return asReveal ? .revealFile(url) : .openFile(url)
        case .icloudDownloading(let expected, _): return .icloudPending(expected)
        case .missing(let expected): return .unavailable("未找到文件：\(expected.lastPathComponent)")
        case .rejectedPathEscape(let raw): return .unavailable("已拦截越界路径：\(raw)")
        case .empty: return .unavailable("路径为空")
        }
    }
}

/// Builds an ingestor-ready v4 YAML frontmatter block for lazy `.md` creation.
enum FocalRecordFormYAMLBuilder {
    private static let keyOrder = [
        "id", "code", "task", "clip", "type", "subtype", "title",
        "parent_id", "project_id", "milestone", "section",
        "status", "priority", "progress", "progress_mode", "weight",
        "owner", "members", "reporter", "reviewer", "watchers",
        "start", "due", "sched", "actual_start", "done", "remind", "rec",
        "est", "act", "rem",
        "summary", "remark", "tags", "depends_on", "risk", "blocked_reason",
        "source", "external_ref", "artifact_path", "phone", "email", "geo", "private"
    ]

    static func suggestedRelativePath(rowID: RowID, rawCells: [ColumnID: String?]) -> String {
        let uid = (rawCells[FocalMTableColumns.uid] ?? nil)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = (uid?.isEmpty == false ? uid! : rowID.rawValue)
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: "\\", with: "-")
        return "tasks/\(base).md"
    }

    static func makeInitialMarkdown(rowID: RowID, rawCells: [ColumnID: String?]) -> String {
        var mapped = FocalYAMLRowMapper.rowToYAML(FocalMappedRow(rowID: rowID, rawCells: rawCells))
        mapped["id"] = mapped["id"] ?? rowID.rawValue
        if mapped["task"] == nil && mapped["clip"] == nil { mapped["task"] = "Y" }
        mapped["status"] = mapped["status"] ?? "todo"

        var lines = ["---"]
        var emitted = Set<String>()
        for key in keyOrder {
            if let value = mapped[key] { lines.append("\(key): \(quote(value))"); emitted.insert(key) }
        }
        for key in mapped.keys.sorted() where !emitted.contains(key) {
            if let value = mapped[key] { lines.append("\(key): \(quote(value))") }
        }
        lines.append(contentsOf: ["---", ""])
        return lines.joined(separator: "\n")
    }

    private static func quote(_ raw: String) -> String {
        let s = raw.replacingOccurrences(of: "\r", with: " ").replacingOccurrences(of: "\n", with: " ")
        let risky = s.isEmpty || s.contains(":") || s.contains("#") || s.contains("\"")
            || s.hasPrefix(" ") || s.hasSuffix(" ") || s.hasPrefix("[") || s.hasPrefix("{")
        guard risky else { return s }
        return "\"\(s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\""))\""
    }
}
