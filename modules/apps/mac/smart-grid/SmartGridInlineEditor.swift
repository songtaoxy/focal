#if os(macOS)
import AppKit
import FocalCore

/// Pure AppKit delegate coordinating inline title rename inside `SmartGridTitleCellView`.
@MainActor
final class SmartGridInlineEditor: NSObject, NSTextFieldDelegate {
    private weak var field: NSTextField?
    private var anchorID: AnchorID?
    private var originalTitle: String = ""
    private var onCommit: ((AnchorID, String) -> Void)?
    private var isEditing: Bool = false

    func attach(to field: NSTextField) {
        self.field = field
        field.delegate = self
    }

    func updateContext(anchorID: AnchorID, title: String, onCommit: ((AnchorID, String) -> Void)?) {
        self.anchorID = anchorID
        self.originalTitle = title
        self.onCommit = onCommit
    }

    func beginEditing() {
        guard let field, !isEditing else { return }
        isEditing = true
        field.attributedStringValue = NSAttributedString(string: originalTitle, attributes: field.attributedStringValue.attributes(at: 0, effectiveRange: nil))
        field.isEditable = true
        field.isSelectable = true
        field.drawsBackground = true
        field.isBezeled = true
        field.bezelStyle = .roundedBezel
        field.window?.makeFirstResponder(field)
        field.currentEditor()?.selectAll(nil)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            finishEditing(commit: false)
            return true
        }
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            finishEditing(commit: true)
            return true
        }
        return false
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        finishEditing(commit: true)
    }

    private func finishEditing(commit: Bool) {
        guard isEditing, let field else { return }
        isEditing = false
        let trimmed = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        field.isEditable = false
        field.isSelectable = false
        field.drawsBackground = false
        field.isBezeled = false
        if commit, !trimmed.isEmpty, trimmed != originalTitle, let anchorID {
            originalTitle = trimmed
            onCommit?(anchorID, trimmed)
        } else {
            field.stringValue = originalTitle
        }
    }
}
#endif
