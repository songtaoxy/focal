#if os(macOS)
import AppKit
import FocalDesign
import FocalVaultBridge
import Foundation
import MTableKernel
import MTableMacWorkbench
import SwiftUI
import VellumDesign

/// Right-side macOS inspector hosting the unified cross-platform `FocalRecordFormSheet`.
/// Tracks `controller.mode` (lightList / projectEng), routes `.filePath` actions through
/// `FocalEntityPopoverBridge` + `ExternalEditorLauncher`, and refreshes the grid on write-back.
struct FocalMacRecordInspectorView: View {
    @ObservedObject var controller: FocalMacMTableSessionController
    let rowID: RowID
    var onClose: (() -> Void)?

    @ObservedObject private var prefs = SourceEditorPreferencesStore.shared
    @Environment(\.colorScheme) private var colorScheme
    @StateObject private var bridge = FocalRecordFormSessionBridge()

    private var activeProfile: FocalRecordFormProfile {
        controller.mode == .lightList ? .lightList : .projectEng
    }

    private var paperTheme: PaperTheme {
        PaperTheme.all.first(where: { $0.id == prefs.paperThemeID }) ?? .baici
    }

    private var attachKey: String {
        let vaultPath = controller.activeVaultRootURL?.path ?? ""
        let ready = controller.activeSyncCoordinator != nil ? "1" : "0"
        return "\(vaultPath)|\(ready)|\(rowID.rawValue)"
    }

    var body: some View {
        let isTasksSheet = (controller.activeTableID == FocalMTableIdentifiers.primaryTableID)
        Group {
            if !isTasksSheet {
                FocalMacGenericRecordSummaryView(
                    controller: controller,
                    tableID: controller.activeTableID,
                    rowID: rowID,
                    onClose: onClose
                )
            } else if controller.activeSyncCoordinator == nil {
                VStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在准备记录检查器…")
                        .font(FocalTypography.caption)
                        .foregroundStyle(FocalColorPalette.secondaryText.color)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                FocalRecordFormSheet(
                    bridge: bridge,
                    paperTheme: paperTheme,
                    showModeSwitcher: true,
                    onCopyText: copyToPasteboard,
                    onOpenFileURL: openFileURL,
                    onRevealFileURL: revealFileURL,
                    onDone: handleDone,
                    contacts: controller.contactPickerItems,
                    onCreateContact: { name in await controller.createContactPickerItem(name: name) },
                    onJumpToContact: { contactRowID, token, colID in
                        if controller.activeTableID == FocalMTableIdentifiers.primaryTableID {
                            controller.selectedRowID = self.rowID
                        }
                        let matchedRowID = contactRowID ?? FocalContactReferenceCodec.matchContactRow(
                            for: token,
                            in: controller.contactsList
                        )?.id
                        controller.jumpToSheet(
                            tableID: FocalMTableIdentifiers.contactsTableID,
                            rowID: matchedRowID,
                            fromColumnID: colID
                        )
                    },
                    onManageContacts: {
                        if controller.activeTableID == FocalMTableIdentifiers.primaryTableID {
                            controller.selectedRowID = self.rowID
                        }
                        controller.jumpToSheet(
                            tableID: FocalMTableIdentifiers.contactsTableID,
                            rowID: nil
                        )
                    }
                )
            }
        }
        .frame(minWidth: 340, idealWidth: 380, maxWidth: 460, maxHeight: .infinity)
        .background(FocalColorPalette.surface(for: .tier1, scheme: colorScheme))
        .task(id: attachKey) {
            guard controller.activeTableID == FocalMTableIdentifiers.primaryTableID,
                  let coord = controller.activeSyncCoordinator else { return }
            await bridge.attach(
                rowID: rowID,
                coordinator: coord,
                profile: activeProfile,
                onDidSyncRow: { [weak controller] syncedRowID, result in
                    await controller?.handleRecordFormSynced(rowID: syncedRowID, writeResult: result)
                }
            )
        }
        .onChange(of: controller.mode) { _, next in
            let target: FocalRecordFormProfile = next == .lightList ? .lightList : .projectEng
            if bridge.profile != target {
                bridge.switchProfile(target)
            }
        }
        .onChange(of: bridge.profile) { _, next in
            let target: FocalMacComplexityMode = next == .lightList ? .lightList : .projectEng
            if controller.mode != target {
                controller.switchMode(target)
            }
        }
        .onDisappear {
            Task { @MainActor in await bridge.commitDirtyAndSync() }
        }
    }

    private func handleDone() {
        Task { @MainActor in
            await bridge.commitDirtyAndSync()
            onClose?()
        }
    }

    private func copyToPasteboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func openFileURL(_ url: URL) {
        let vaultRoot = controller.activeVaultRootURL ?? bridge.vaultRootURL
        let handlers = FocalEntityPopoverBridge.shared.makeCustomOpenHandlers(
            vaultRootURL: vaultRoot,
            recordID: rowID.rawValue,
            anchorWindow: NSApp.keyWindow
        )
        let fileValue = MTableFilePathValue(path: url.path)
        if url.pathExtension.lowercased() == "md" {
            switch prefs.defaultOpenMode {
            case .vellumLite: _ = handlers.openInHost?(url, fileValue)
            case .systemDefault: _ = handlers.openWithDefaultApp?(url, fileValue)
            case .externalTool: _ = handlers.openWithTool?(url, fileValue)
            }
        } else {
            _ = handlers.openWithDefaultApp?(url, fileValue)
        }
    }

    private func revealFileURL(_ url: URL) {
        let vaultRoot = controller.activeVaultRootURL ?? bridge.vaultRootURL
        let revealed: Bool? = try? FocalEntityPopoverBridge.shared.bookmarkStore.withSecurityScopedAccess(
            for: url.path,
            packageParentURL: vaultRoot
        ) { scopedURL, _ in
            NSWorkspace.shared.activateFileViewerSelecting([scopedURL])
            return true
        }
        if revealed != true {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }
}
#endif
