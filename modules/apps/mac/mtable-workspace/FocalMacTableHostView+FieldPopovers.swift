#if os(macOS)
import AppKit
import FocalVaultBridge
import Foundation
import MTableKernel
import MTableLayout
import MTableMacWorkbench
import MTableSurface

extension FocalMacTableHostView.Coordinator: NSPopoverDelegate {
    /// Dispatches native `MTableMacWorkbench` editor popovers by `column.typeID`.
    /// Returns `true` when the column is handled by a native popover (skipping inline TextKit 2 editing).
    func presentFieldPopoverIfNeeded(
        coord: CellCoordinate,
        rowID: RowID,
        column: ColumnDefinition,
        screenFrame: CGRect
    ) -> Bool {
        let initial = cellRawValue(rowID: rowID, columnID: column.id)
        let typeID = column.typeID

        let viewController: NSViewController?
        if sheetTab == .tasks && FocalMTableColumns.peopleSingleColumns.contains(column.id) {
            viewController = makePeoplePickerPopover(rowID: rowID, column: column, initialRaw: initial, isMultiSelect: false)
        } else if sheetTab == .tasks && FocalMTableColumns.peopleMultiColumns.contains(column.id) {
            viewController = makePeoplePickerPopover(rowID: rowID, column: column, initialRaw: initial, isMultiSelect: true)
        } else if sheetTab == .tasks && column.id == FocalMTableColumns.parentID {
            viewController = makeReferencePickerPopover(rowID: rowID, columnID: column.id, isMultiSelect: false)
        } else if sheetTab == .tasks && column.id == FocalMTableColumns.dependsOn {
            viewController = makeReferencePickerPopover(rowID: rowID, columnID: column.id, isMultiSelect: true)
        } else if typeID == .date || typeID == ExtendedFieldTypeID.dateTime.fieldTypeID {
            let includeTime = typeID == ExtendedFieldTypeID.dateTime.fieldTypeID
            viewController = makeDatePickerPopover(
                initialRaw: initial,
                includeTime: includeTime,
                rowID: rowID,
                columnID: column.id
            )
        } else if typeID == .singleSelect || typeID == .multiSelect {
            viewController = makeSelectOptionsPopover(
                initialRaw: initial,
                column: column,
                isMultiSelect: typeID == .multiSelect,
                rowID: rowID
            )
        } else if typeID == ExtendedFieldTypeID.phone.fieldTypeID {
            viewController = makePhonePopover(initialRaw: initial, rowID: rowID, columnID: column.id)
        } else if typeID == ExtendedFieldTypeID.email.fieldTypeID {
            viewController = makeEmailPopover(initialRaw: initial, rowID: rowID, columnID: column.id)
        } else if typeID == ExtendedFieldTypeID.geoLocation.fieldTypeID {
            viewController = makeGeoLocationPopover(initialRaw: initial, rowID: rowID, columnID: column.id)
        } else {
            viewController = nil
        }

        guard let contentVC = viewController else { return false }
        showFieldPopover(contentVC, relativeTo: screenFrame)
        return true
    }

    func presentParentPickerPopover(rowID: RowID, screenFrame: CGRect) {
        let vc = makeReferencePickerPopover(rowID: rowID, columnID: FocalMTableColumns.parentID, isMultiSelect: false)
        showFieldPopover(vc, relativeTo: screenFrame)
    }

    func presentUniqueIDInfoPopover(rowID: RowID, screenFrame: CGRect) {
        let raw = controller.rawValue(rowID: rowID, columnID: FocalMTableColumns.uid)
        let uid = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let vc = WorkspaceUniqueIDInfoPopover(rawID: uid.isEmpty ? rowID.rawValue : uid)
        showFieldPopover(vc, relativeTo: screenFrame)
    }

    private func showFieldPopover(_ contentVC: NSViewController, relativeTo screenFrame: CGRect) {
        dismissActiveFieldPopover()
        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self
        popover.contentViewController = contentVC
        activeFieldPopover = popover
        let anchorRect = CGRect(
            x: screenFrame.minX,
            y: screenFrame.minY,
            width: max(24, screenFrame.width),
            height: max(20, screenFrame.height)
        )
        popover.show(relativeTo: anchorRect, of: surfaceView, preferredEdge: .maxY)
    }

    func dismissActiveFieldPopover() {
        guard let popover = activeFieldPopover else { return }
        activeFieldPopover = nil
        if popover.isShown {
            popover.performClose(nil)
        }
    }

    func popoverDidClose(_ notification: Notification) {
        if let closed = notification.object as? NSPopover, closed === activeFieldPopover {
            activeFieldPopover = nil
        }
    }

    private func commitPopoverValue(rowID: RowID, columnID: ColumnID, value: String?) {
        dismissActiveFieldPopover()
        let normalized = value.flatMap { raw -> String? in
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        Task { [weak self] in
            await self?.writeCellValue(rowID: rowID, columnID: columnID, value: normalized)
        }
    }

    private func makePeoplePickerPopover(rowID: RowID, column: ColumnDefinition, initialRaw: String, isMultiSelect: Bool) -> FocalMacPeoplePickerPopover {
        FocalMacPeoplePickerPopover(
            columnTitle: column.name, isMultiSelect: isMultiSelect, contacts: controller.contactPickerItems,
            initialRaw: initialRaw, palette: surfaceView.palette,
            onCommit: { [weak self] updated in self?.commitPopoverValue(rowID: rowID, columnID: column.id, value: updated) },
            onCreateAndSelect: { [weak self] name in await self?.controller.createContactPickerItem(name: name) },
            onJumpToContact: { [weak self] contactRowID, token in
                guard let self else { return }
                self.dismissActiveFieldPopover()
                self.controller.selectedRowID = rowID
                if let contactRowID { self.controller.jumpToContact(rowID: contactRowID, from: column.id) }
                else { self.controller.jumpToContact(matching: token, from: column.id) }
            },
            onManageContacts: { [weak self] in self?.controller.switchTab(.contacts) },
            onDismiss: { [weak self] in self?.dismissActiveFieldPopover() }
        )
    }

    private func makeDatePickerPopover(
        initialRaw: String,
        includeTime: Bool,
        rowID: RowID,
        columnID: ColumnID
    ) -> WorkspaceDatePickerPopover {
        WorkspaceDatePickerPopover(
            initialRaw: initialRaw,
            includeTime: includeTime,
            palette: surfaceView.palette,
            onCommit: { [weak self] updated in
                self?.commitPopoverValue(rowID: rowID, columnID: columnID, value: updated)
            },
            onDismiss: { [weak self] in
                self?.dismissActiveFieldPopover()
            }
        )
    }

    private func makeSelectOptionsPopover(
        initialRaw: String,
        column: ColumnDefinition,
        isMultiSelect: Bool,
        rowID: RowID
    ) -> WorkspaceSelectOptionsPopover {
        let selected = isMultiSelect
            ? WorkspaceSelectOptionsPopover.parseSelection(raw: initialRaw, options: column.options)
            : (initialRaw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? [] : [initialRaw])

        var effectiveOptions = column.options
        if isMultiSelect {
            let existingIDs = Set(effectiveOptions.map(\.id))
            for token in selected where !existingIDs.contains(token) {
                effectiveOptions.append(SelectOption(id: token, label: token, color: .slate))
            }
        }

        let createHandler: ((String, FieldColor) -> Void)? = isMultiSelect ? { _, _ in } : nil
        return WorkspaceSelectOptionsPopover(
            isMultiSelect: isMultiSelect,
            options: effectiveOptions,
            selected: selected,
            palette: surfaceView.palette,
            onCreateOption: createHandler,
            onCommitSelection: { [weak self] values in
                let formatted = WorkspaceSelectOptionsPopover.formatSelection(values, isMultiSelect: isMultiSelect)
                self?.commitPopoverValue(rowID: rowID, columnID: column.id, value: formatted.isEmpty ? nil : formatted)
            },
            onDismiss: { [weak self] in
                self?.dismissActiveFieldPopover()
            }
        )
    }

    private func makePhonePopover(
        initialRaw: String,
        rowID: RowID,
        columnID: ColumnID
    ) -> WorkspacePhoneActionPopover {
        WorkspacePhoneActionPopover(
            initialRaw: initialRaw,
            startInEditMode: initialRaw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            onCommit: { [weak self] updated in
                self?.commitPopoverValue(rowID: rowID, columnID: columnID, value: updated)
            }
        )
    }

    private func makeEmailPopover(
        initialRaw: String,
        rowID: RowID,
        columnID: ColumnID
    ) -> WorkspaceEmailActionPopover {
        WorkspaceEmailActionPopover(
            initialRaw: initialRaw,
            startInEditMode: initialRaw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            onCommit: { [weak self] updated in
                self?.commitPopoverValue(rowID: rowID, columnID: columnID, value: updated)
            }
        )
    }

    private func makeReferencePickerPopover(
        rowID: RowID,
        columnID: ColumnID,
        isMultiSelect: Bool
    ) -> FocalTaskReferencePickerPopover {
        let raw = controller.rawValue(rowID: rowID, columnID: columnID)
        let initialIDs = isMultiSelect
            ? FocalTaskReferencePickerModel.parseCommaIDs(raw)
            : (raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? [] : [raw.trimmingCharacters(in: .whitespacesAndNewlines)])
        let candidates = FocalTaskReferencePickerModel.buildCandidates(
            rows: controller.baseRows,
            excludingRowID: rowID,
            excludeDescendants: !isMultiSelect,
            excludeDependents: isMultiSelect
        )
        return FocalTaskReferencePickerPopover(
            isMultiSelect: isMultiSelect,
            candidates: candidates,
            initialSelectedIDs: initialIDs,
            palette: surfaceView.palette,
            onCommitSingle: { [weak self] selected in
                self?.commitPopoverValue(rowID: rowID, columnID: columnID, value: selected)
            },
            onCommitMulti: { [weak self] selected in
                let formatted = FocalTaskReferencePickerModel.formatCommaIDs(selected)
                self?.commitPopoverValue(rowID: rowID, columnID: columnID, value: formatted.isEmpty ? nil : formatted)
            },
            onDismiss: { [weak self] in
                self?.dismissActiveFieldPopover()
            }
        )
    }

    private func makeGeoLocationPopover(
        initialRaw: String,
        rowID: RowID,
        columnID: ColumnID
    ) -> WorkspaceGeoLocationPopover {
        WorkspaceGeoLocationPopover(
            initialRaw: initialRaw,
            onCommit: { [weak self] updated in
                self?.commitPopoverValue(rowID: rowID, columnID: columnID, value: updated)
            }
        )
    }
}
#endif
