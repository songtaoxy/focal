#if os(macOS)
import AppKit
import FocalCore
import FocalDesign

/// Pure AppKit cell reuse factory for YAML v2 management columns (borderless micro-capsules & monospaced values).
@MainActor
enum SmartGridManagementCellFactory {
    static let pillID = NSUserInterfaceItemIdentifier("SmartGrid.cell.mgmt.pill")
    static let numericPillID = NSUserInterfaceItemIdentifier("SmartGrid.cell.mgmt.numericPill")
    static let monoLeadingID = NSUserInterfaceItemIdentifier("SmartGrid.cell.mgmt.monoLeading")
    static let monoTrailingID = NSUserInterfaceItemIdentifier("SmartGrid.cell.mgmt.monoTrailing")

    static func makeCell(
        for task: TaskNode,
        column: SmartGridColumnSpec,
        key: String,
        in outlineView: NSOutlineView
    ) -> NSView {
        switch key {
        case "type", "risk", "progress_mode", "owner":
            let cell = reuse(pillID, in: outlineView) {
                SmartGridManagementPillCellView(
                    identifier: pillID,
                    monospacedNumeric: false,
                    alignTrailing: false
                )
            }
            cell.configure(content: capsuleContent(for: task, key: key))
            return cell

        case "progress", "weight":
            let cell = reuse(numericPillID, in: outlineView) {
                SmartGridManagementPillCellView(
                    identifier: numericPillID,
                    monospacedNumeric: true,
                    alignTrailing: true
                )
            }
            cell.configure(content: capsuleContent(for: task, key: key))
            return cell

        case "code", "depends_on":
            return makeMonoCell(for: task, key: key, alignTrailing: false, in: outlineView)

        case "start", "actual_start", "rem":
            return makeMonoCell(for: task, key: key, alignTrailing: true, in: outlineView)

        default:
            let id = column.isNumeric ? SmartGridCellFactory.numericID : SmartGridCellFactory.textID
            let cell = reuse(id, in: outlineView) {
                SmartGridTextCellView(identifier: id, isNumeric: column.isNumeric)
            }
            let text = SmartGridColumnRegistry.managementDisplayText(for: task, key: key)
            cell.configure(text: text, isMuted: isMuted(text: text, status: task.status))
            return cell
        }
    }

    static func capsuleContent(for task: TaskNode, key: String) -> (text: String, tint: FocalAdaptiveColor)? {
        guard let mgmt = task.meta.management else { return nil }
        switch key {
        case "type":
            guard let type = mgmt.type else { return nil }
            return (type.rawValue, typeTint(for: type))
        case "risk":
            guard let risk = mgmt.risk else { return nil }
            return (risk.rawValue, riskTint(for: risk))
        case "progress":
            guard let raw = mgmt.progress else { return nil }
            let value = TaskManagementMeta.clampProgress(raw)
            return ("\(value)%", progressTint(for: value, status: task.status))
        case "progress_mode":
            guard let mode = mgmt.progressMode else { return nil }
            let tint = mode == .manual ? FocalColorPalette.statusDoing : FocalColorPalette.neutralTag
            return (mode.rawValue, tint)
        case "owner":
            guard let owner = mgmt.owner?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !owner.isEmpty else { return nil }
            return (owner, FocalColorPalette.tagToken(for: owner))
        case "weight":
            guard let weight = mgmt.weight, weight.isFinite, weight > 0 else { return nil }
            let tint = weight >= 2.0 ? FocalColorPalette.priorityP1 : FocalColorPalette.neutralTag
            return (formatWeight(weight), tint)
        default:
            return nil
        }
    }

    static func typeTint(for type: TaskKindType) -> FocalAdaptiveColor {
        switch type {
        case .epic: return FocalColorPalette.privateFence
        case .milestone: return FocalColorPalette.priorityP1
        case .feature: return FocalColorPalette.statusDoing
        case .task: return FocalColorPalette.neutralTag
        case .bug: return FocalColorPalette.statusBlocked
        case .research: return FocalColorPalette.localFence
        case .ops: return FocalColorPalette.priorityP2
        case .meeting: return FocalColorPalette.secondaryText
        case .doc: return FocalColorPalette.statusDone
        }
    }

    static func riskTint(for risk: RiskLevel) -> FocalAdaptiveColor {
        switch risk {
        case .high: return FocalColorPalette.statusBlocked
        case .medium: return FocalColorPalette.priorityP1
        case .low: return FocalColorPalette.statusDone
        }
    }

    static func progressTint(for progress: Int, status: TaskStatus) -> FocalAdaptiveColor {
        if progress >= 100 { return FocalColorPalette.statusDone }
        if status == .blocked { return FocalColorPalette.statusBlocked }
        if status == .canceled { return FocalColorPalette.tertiaryText }
        return progress > 0 ? FocalColorPalette.statusDoing : FocalColorPalette.secondaryText
    }

    static func formatWeight(_ value: Double) -> String {
        guard value.isFinite else { return "—" }
        if value.rounded() == value && value >= 0 && value < 1e9 {
            return String(Int(value))
        }
        return String(format: "%.2f", value)
            .replacingOccurrences(of: #"\.?0+$"#, with: "", options: .regularExpression)
    }

    private static func makeMonoCell(
        for task: TaskNode,
        key: String,
        alignTrailing: Bool,
        in outlineView: NSOutlineView
    ) -> NSView {
        let id = alignTrailing ? monoTrailingID : monoLeadingID
        let cell = reuse(id, in: outlineView) {
            SmartGridManagementMonoCellView(identifier: id, alignTrailing: alignTrailing)
        }
        let text = SmartGridColumnRegistry.managementDisplayText(for: task, key: key)
        cell.configure(text: text, isMuted: isMuted(text: text, status: task.status))
        return cell
    }

    private static func isMuted(text: String, status: TaskStatus) -> Bool {
        text == "—" || status == .done || status == .canceled
    }

    private static func reuse<T: NSView>(
        _ id: NSUserInterfaceItemIdentifier,
        in ov: NSOutlineView,
        make: () -> T
    ) -> T {
        (ov.makeView(withIdentifier: id, owner: nil) as? T) ?? make()
    }
}

/// Borderless single-capsule cell reusing `SmartGridCapsuleView` for management enum/owner/numeric pills.
@MainActor
final class SmartGridManagementPillCellView: NSTableCellView {
    private let capsule: SmartGridCapsuleView
    private let emptyLabel = NSTextField(labelWithString: "—")

    init(
        identifier: NSUserInterfaceItemIdentifier,
        monospacedNumeric: Bool,
        alignTrailing: Bool
    ) {
        self.capsule = SmartGridCapsuleView(monospacedNumeric: monospacedNumeric)
        super.init(frame: .zero)
        self.identifier = identifier
        emptyLabel.font = .systemFont(ofSize: FocalTypography.captionMetric.pointSize)
        emptyLabel.textColor = SmartGridPalette.nsColor(FocalColorPalette.tertiaryText)
        emptyLabel.alignment = alignTrailing ? .right : .left
        capsule.translatesAutoresizingMaskIntoConstraints = false
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(capsule)
        addSubview(emptyLabel)
        if alignTrailing {
            NSLayoutConstraint.activate([
                capsule.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
                capsule.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 2),
                capsule.centerYAnchor.constraint(equalTo: centerYAnchor),
                emptyLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
                emptyLabel.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 4),
                emptyLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            ])
        } else {
            NSLayoutConstraint.activate([
                capsule.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
                capsule.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -2),
                capsule.centerYAnchor.constraint(equalTo: centerYAnchor),
                emptyLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
                emptyLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -4),
                emptyLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            ])
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Unsupported") }

    func configure(content: (text: String, tint: FocalAdaptiveColor)?) {
        if let content {
            capsule.isHidden = false
            emptyLabel.isHidden = true
            capsule.configure(text: content.text, tint: content.tint)
        } else {
            capsule.isHidden = true
            emptyLabel.isHidden = false
        }
    }
}

/// Monospaced-digit value cell for `code`, `depends_on`, dates, and remaining effort.
@MainActor
final class SmartGridManagementMonoCellView: NSTableCellView {
    private let label = NSTextField(labelWithString: "")

    init(identifier: NSUserInterfaceItemIdentifier, alignTrailing: Bool) {
        super.init(frame: .zero)
        self.identifier = identifier
        let size = FocalTypography.captionMetric.pointSize
        label.font = .monospacedDigitSystemFont(ofSize: size, weight: alignTrailing ? .medium : .regular)
        label.alignment = alignTrailing ? .right : .left
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Unsupported") }

    func configure(text: String, isMuted: Bool) {
        label.stringValue = text
        label.textColor = SmartGridPalette.nsColor(
            isMuted ? FocalColorPalette.tertiaryText : FocalColorPalette.secondaryText
        )
    }
}
#endif
