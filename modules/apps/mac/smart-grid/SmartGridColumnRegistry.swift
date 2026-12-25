#if os(macOS)
import AppKit
import FocalCore
import FocalDesign

/// Converts `FocalAdaptiveColor` tokens to AppKit dynamic `NSColor`/`CGColor` values.
enum SmartGridPalette {
    static func nsColor(_ adaptive: FocalAdaptiveColor, alphaScale: Double = 1.0) -> NSColor {
        let (light, dark) = (adaptive.light, adaptive.dark)
        return NSColor(name: nil) { appearance in
            let t = isDark(appearance) ? dark : light
            return NSColor(srgbRed: t.red, green: t.green, blue: t.blue, alpha: t.alpha * alphaScale)
        }
    }

    static func cgColor(_ adaptive: FocalAdaptiveColor, for appearance: NSAppearance, alphaScale: Double = 1.0) -> CGColor {
        let t = isDark(appearance) ? adaptive.dark : adaptive.light
        return CGColor(srgbRed: t.red, green: t.green, blue: t.blue, alpha: t.alpha * alphaScale)
    }

    static func isDark(_ appearance: NSAppearance) -> Bool {
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }
}

/// Semantic classification of built-in and dynamic `[key:: value]` SmartGrid columns.
enum SmartGridColumnKind: Sendable, Equatable, Hashable {
    case status, title, priority, due, scheduled, done, remind
    case est, act, tags, project, section, recurrence, lineNumber, anchor
    case management(String)
    case custom(String)
}

/// Resolved AppKit table column specification derived from `ViewSpec.columns`.
struct SmartGridColumnSpec: Sendable, Equatable, Hashable, Identifiable {
    let id: String
    let title: String
    let kind: SmartGridColumnKind
    let width: CGFloat
    let minWidth: CGFloat
    let maxWidth: CGFloat
    let isNumeric: Bool
    let isResizable: Bool
    let isTitleOutlineColumn: Bool
    let identifier: NSUserInterfaceItemIdentifier

    init(
        id: String, title: String, kind: SmartGridColumnKind,
        width: CGFloat, minWidth: CGFloat, maxWidth: CGFloat,
        isNumeric: Bool = false, isResizable: Bool = true, isTitleOutlineColumn: Bool = false
    ) {
        self.id = id
        self.title = title
        self.kind = kind
        self.width = width
        self.minWidth = minWidth
        self.maxWidth = maxWidth
        self.isNumeric = isNumeric
        self.isResizable = isResizable
        self.isTitleOutlineColumn = isTitleOutlineColumn
        self.identifier = NSUserInterfaceItemIdentifier("SmartGrid.col.\(id)")
    }
}

/// Maps declarative `ViewSpec.columns` keys to `NSTableColumn` specs and cell display strings.
@MainActor
final class SmartGridColumnRegistry {
    static let fallbackKeys = ["status", "title", "priority", "owner", "progress", "risk", "due", "est", "act", "tags", "project"]

    static func columnTitle(for key: String) -> String {
        makeSpec(for: key, widthOverride: nil).title
    }
    private var widthOverrides: [String: CGFloat] = [:]
    private(set) var activeSpecs: [SmartGridColumnSpec] = []

    /// Builds ordered column specs, ensuring a `title` outline column always exists.
    func resolve(columns: [String]) -> [SmartGridColumnSpec] {
        let rawKeys = columns.isEmpty ? Self.fallbackKeys : columns
        var seen = Set<String>()
        var specs: [SmartGridColumnSpec] = []
        specs.reserveCapacity(rawKeys.count + 1)
        for raw in rawKeys {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed).inserted else { continue }
            specs.append(Self.makeSpec(for: trimmed, widthOverride: widthOverrides[trimmed]))
        }
        if !specs.contains(where: { $0.isTitleOutlineColumn }) {
            let titleSpec = Self.makeSpec(for: "title", widthOverride: widthOverrides["title"])
            specs.insert(titleSpec, at: specs.first?.kind == .status ? min(1, specs.count) : 0)
        }
        return specs
    }

    /// Records user-resized column width in memory (zero main-thread disk I/O).
    func recordWidth(_ width: CGFloat, forColumnID id: String) {
        if width > 0 { widthOverrides[id] = width }
    }

    /// Synchronizes `NSOutlineView` columns only when the column list changes.
    func syncColumns(on outlineView: NSOutlineView, requestedColumns: [String]) {
        let nextSpecs = resolve(columns: requestedColumns)
        let unchanged = activeSpecs.map(\.id) == nextSpecs.map(\.id)
            && outlineView.tableColumns.count == nextSpecs.count
        guard !unchanged else { return }

        for existing in outlineView.tableColumns {
            let key = existing.identifier.rawValue.replacingOccurrences(of: "SmartGrid.col.", with: "")
            widthOverrides[key] = existing.width
        }
        for existing in outlineView.tableColumns.reversed() {
            outlineView.removeTableColumn(existing)
        }

        var outlineColumn: NSTableColumn?
        for spec in nextSpecs {
            let col = NSTableColumn(identifier: spec.identifier)
            col.title = spec.title
            col.width = widthOverrides[spec.id] ?? spec.width
            col.minWidth = spec.minWidth
            col.maxWidth = spec.maxWidth
            col.resizingMask = spec.isResizable ? [.userResizingMask, .autoresizingMask] : []
            if spec.isNumeric { col.headerCell.alignment = .right }
            else if spec.kind == .status { col.headerCell.alignment = .center }
            outlineView.addTableColumn(col)
            if spec.isTitleOutlineColumn { outlineColumn = col }
        }
        if let outlineColumn { outlineView.outlineTableColumn = outlineColumn }
        activeSpecs = nextSpecs
    }

    func spec(for tableColumn: NSTableColumn?) -> SmartGridColumnSpec? {
        guard let identifier = tableColumn?.identifier else { return nil }
        return activeSpecs.first(where: { $0.identifier == identifier })
    }

    /// Formats a task field as plain text for lightweight recycled text/numeric cells.
    static func displayText(for task: TaskNode, column: SmartGridColumnSpec) -> String {
        switch column.kind {
        case .status: return task.status.dslToken
        case .title: return task.title
        case .priority: return task.meta.priority?.dslToken ?? "—"
        case .due: return task.meta.due ?? "—"
        case .scheduled: return task.meta.scheduled ?? "—"
        case .done: return task.meta.done ?? "—"
        case .remind: return task.meta.remind ?? "—"
        case .est: return task.meta.estimatedMinutes.map(FocalDurationFormatter.format(minutes:)) ?? "—"
        case .act: return task.meta.actualMinutes.map(FocalDurationFormatter.format(minutes:)) ?? "—"
        case .tags:
            var parts = task.meta.isPrivate ? ["#private"] : []
            parts.append(contentsOf: task.meta.tags)
            return parts.isEmpty ? "—" : parts.joined(separator: " ")
        case .project: return task.projectPath.isEmpty ? "—" : task.projectPath
        case .section: return task.section.isEmpty ? "—" : task.section
        case .recurrence: return task.meta.recurrence ?? "—"
        case .lineNumber: return "L\(task.lineNumber)"
        case .anchor: return task.anchorID.markdownToken
        case .management(let key): return Self.managementDisplayText(for: task, key: key)
        case .custom(let key): return task.meta.customColumns[key] ?? "—"
        }
    }

    typealias ColumnPreset = (String, SmartGridColumnKind, CGFloat, CGFloat, CGFloat, Bool, Bool, Bool)

    private static func makeSpec(for key: String, widthOverride: CGFloat?) -> SmartGridColumnSpec {
        let normalized = key.lowercased()
        let p: ColumnPreset
        switch normalized {
        case "status": p = ("状态", .status, 44, 40, 56, false, false, false)
        case "title": p = ("任务", .title, 340, 200, 960, false, true, true)
        case "priority": p = ("优先级", .priority, 72, 58, 110, false, true, false)
        case "due": p = ("截止", .due, 96, 80, 140, true, true, false)
        case "scheduled", "sched": p = ("计划", .scheduled, 96, 80, 140, true, true, false)
        case "done": p = ("完成", .done, 96, 80, 140, true, true, false)
        case "remind": p = ("提醒", .remind, 112, 84, 160, true, true, false)
        case "est": p = ("预估", .est, 70, 56, 110, true, true, false)
        case "act": p = ("实际", .act, 70, 56, 110, true, true, false)
        case "tags": p = ("标签", .tags, 150, 96, 280, false, true, false)
        case "project": p = ("项目", .project, 156, 96, 320, false, true, false)
        case "section": p = ("章节", .section, 132, 84, 260, false, true, false)
        case "recurrence", "rec": p = ("周期", .recurrence, 84, 68, 140, false, true, false)
        case "linenumber", "line": p = ("行", .lineNumber, 56, 44, 88, true, true, false)
        case "anchor": p = ("锚点", .anchor, 76, 64, 100, true, true, false)
        default:
            p = managementPreset(for: normalized) ?? (key, .custom(key), 112, 72, 260, false, true, false)
        }
        let width = widthOverride.map { min(max($0, p.3), p.4) } ?? p.2
        return SmartGridColumnSpec(
            id: key, title: p.0, kind: p.1, width: width, minWidth: p.3, maxWidth: p.4,
            isNumeric: p.5, isResizable: p.6, isTitleOutlineColumn: p.7
        )
    }
}
#endif
