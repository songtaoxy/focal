#if os(macOS)
import AppKit
import FocalVaultBridge
import Foundation
import MTableKernel

/// Batch subtask title resolution, persistence, and AppKit modal accessory view.
@MainActor
enum FocalMacSubtaskBatchSupport {
    static let maxBatchSubtaskCount = 50

    static func resolveSubtaskTitles(rawText: String, count: Int) -> [String] {
        let clampedCount = min(max(count, 1), maxBatchSubtaskCount)
        let lines = rawText
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !lines.isEmpty else { return [] }
        if lines.count == 1 {
            guard clampedCount > 1 else { return [lines[0]] }
            return (1...clampedCount).map { "\(lines[0]) \($0)" }
        }
        return Array(lines.prefix(maxBatchSubtaskCount))
    }

    @discardableResult
    static func createBatchSubtasks(
        titles: [String],
        parentRowID: RowID,
        controller: FocalMacMTableSessionController
    ) async -> [RowID] {
        guard !titles.isEmpty, let coord = controller.syncCoordinator else { return [] }
        let uid = controller.rawValue(rowID: parentRowID, columnID: FocalMTableColumns.uid)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let parentToken = uid.isEmpty ? parentRowID.rawValue : uid
        var createdIDs: [RowID] = []
        createdIDs.reserveCapacity(titles.count)
        do {
            for title in titles {
                let childID = try await coord.insertLightweightTodo(
                    title: title,
                    extraCells: [FocalMTableColumns.parentID: parentToken]
                )
                createdIDs.append(childID)
            }
            if controller.collapsedRowIDs.contains(parentRowID) {
                controller.toggleCollapse(rowID: parentRowID)
            }
            await controller.reloadFromStore(coord)
            if let lastID = createdIDs.last {
                controller.selectedRowID = lastID
            }
            controller.lastSyncNote = createdIDs.count == 1
                ? "已新增子任务"
                : "已批量新增 \(createdIDs.count) 条子任务"
        } catch {
            if !createdIDs.isEmpty {
                if controller.collapsedRowIDs.contains(parentRowID) {
                    controller.toggleCollapse(rowID: parentRowID)
                }
                await controller.reloadFromStore(coord)
                if let lastID = createdIDs.last {
                    controller.selectedRowID = lastID
                }
            }
            controller.errorMessage = "新增子任务失败：\(error.localizedDescription)"
        }
        return createdIDs
    }

    static func presentBatchDialog(parentRowID: RowID, controller: FocalMacMTableSessionController) {
        let alert = NSAlert()
        alert.messageText = "新增子任务"
        let parentTitle = controller.rawValue(rowID: parentRowID, columnID: FocalMTableColumns.title)
        alert.informativeText = parentTitle.isEmpty ? "将自动关联当前任务为父任务。" : "将自动归属到「\(parentTitle)」。"
        let accessory = FocalMacSubtaskBatchAccessory()
        alert.accessoryView = accessory.container
        alert.window.initialFirstResponder = accessory.textView
        alert.addButton(withTitle: "创建")
        alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let titles = resolveSubtaskTitles(
            rawText: accessory.textView.string,
            count: accessory.resolvedCount
        )
        guard !titles.isEmpty else { return }
        Task { @MainActor in
            _ = await createBatchSubtasks(
                titles: titles,
                parentRowID: parentRowID,
                controller: controller
            )
        }
    }
}

@MainActor
final class FocalMacSubtaskBatchAccessory: NSObject, NSTextFieldDelegate {
    let container = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 142))
    let textView: NSTextView
    let countField = NSTextField(frame: NSRect(x: 44, y: 4, width: 52, height: 24))
    let stepper = NSStepper(frame: NSRect(x: 100, y: 2, width: 19, height: 27))

    var resolvedCount: Int {
        let maxCount = FocalMacSubtaskBatchSupport.maxBatchSubtaskCount
        let parsed = Int(countField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines))
        return min(max(parsed ?? stepper.integerValue, 1), maxCount)
    }

    override init() {
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 54, width: 320, height: 84))
        scrollView.hasVerticalScroller = true
        scrollView.borderType = .bezelBorder
        let tv = NSTextView(frame: NSRect(x: 0, y: 0, width: 304, height: 84))
        tv.isRichText = false
        tv.isEditable = true
        tv.isSelectable = true
        tv.allowsUndo = true
        tv.font = .systemFont(ofSize: 13)
        tv.textContainerInset = NSSize(width: 4, height: 4)
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.autoresizingMask = [.width]
        tv.textContainer?.widthTracksTextView = true
        scrollView.documentView = tv
        textView = tv
        super.init()

        let hint = NSTextField(labelWithString: "每行 1 条标题；单行 + 数量 > 1 自动递增序号")
        hint.font = .systemFont(ofSize: 11)
        hint.textColor = .secondaryLabelColor
        hint.frame = NSRect(x: 0, y: 32, width: 320, height: 16)

        let countLabel = NSTextField(labelWithString: "数量：")
        countLabel.font = .systemFont(ofSize: 12)
        countLabel.frame = NSRect(x: 0, y: 7, width: 42, height: 18)

        let maxCount = FocalMacSubtaskBatchSupport.maxBatchSubtaskCount
        countField.stringValue = "1"
        countField.alignment = .right
        countField.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        countField.delegate = self

        stepper.minValue = 1
        stepper.maxValue = Double(maxCount)
        stepper.increment = 1
        stepper.integerValue = 1
        stepper.valueWraps = false
        stepper.target = self
        stepper.action = #selector(stepperChanged(_:))

        let rangeLabel = NSTextField(labelWithString: "（1–\(maxCount)）")
        rangeLabel.font = .systemFont(ofSize: 11)
        rangeLabel.textColor = .secondaryLabelColor
        rangeLabel.frame = NSRect(x: 124, y: 7, width: 64, height: 16)

        container.addSubview(scrollView)
        container.addSubview(hint)
        container.addSubview(countLabel)
        container.addSubview(countField)
        container.addSubview(stepper)
        container.addSubview(rangeLabel)
    }

    @objc private func stepperChanged(_ sender: NSStepper) {
        countField.stringValue = String(sender.integerValue)
    }

    func controlTextDidChange(_ obj: Notification) {
        guard let parsed = Int(countField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)) else { return }
        let maxCount = FocalMacSubtaskBatchSupport.maxBatchSubtaskCount
        stepper.integerValue = min(max(parsed, 1), maxCount)
    }
}
#endif
