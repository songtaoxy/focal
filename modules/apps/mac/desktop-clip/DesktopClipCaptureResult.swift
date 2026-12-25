#if os(macOS)
import AppKit
import FocalCore
import Foundation

/// Trigger origin that initiated a desktop clip capture.
enum DesktopClipTriggerKind: Sendable {
    case hotkey
    case selectionPopover
    case clipboardPopover
}

/// Captured desktop selection payload ready for the floating clip panel.
struct DesktopClipCaptureResult: Sendable {
    var sourceMeta: ClipSourceMeta
    var adapterKind: ClipAppAdapterKind
    var selectionType: ClipSelectionType
    var markdownExcerpt: String
    var plainTextExcerpt: String
    var sentenceContext: String
    var inferredLanguage: String?
    var hasAccessibilityPermission: Bool
    var usedAxFallback: Bool
}

/// Lossless full-item snapshot of `NSPasteboard.general` used to restore clipboard state after `⌘C`.
struct DesktopClipPasteboardSnapshot: Sendable {
    struct ItemEntry: Sendable {
        let typeRawValue: String
        let data: Data
    }

    struct ItemSnapshot: Sendable {
        let entries: [ItemEntry]
    }

    let items: [ItemSnapshot]

    static func capture(from pasteboard: NSPasteboard = .general) -> DesktopClipPasteboardSnapshot {
        let items = (pasteboard.pasteboardItems ?? []).map { item in
            let entries: [ItemEntry] = item.types.compactMap { type in
                guard let data = item.data(forType: type) else { return nil }
                return ItemEntry(typeRawValue: type.rawValue, data: data)
            }
            return ItemSnapshot(entries: entries)
        }
        return DesktopClipPasteboardSnapshot(items: items)
    }

    func restore(to pasteboard: NSPasteboard = .general) {
        pasteboard.clearContents()
        guard !items.isEmpty else { return }
        let restored: [NSPasteboardItem] = items.map { snapshotItem in
            let pbItem = NSPasteboardItem()
            for entry in snapshotItem.entries {
                pbItem.setData(entry.data, forType: NSPasteboard.PasteboardType(entry.typeRawValue))
            }
            return pbItem
        }
        pasteboard.writeObjects(restored)
    }
}
#endif
