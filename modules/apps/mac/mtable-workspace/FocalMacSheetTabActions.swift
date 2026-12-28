#if os(macOS)
import AppKit
import FocalDesign
import MTableKernel
import MTableMacWorkbench
import MTableSurface
import SwiftUI

/// Bridges `MTableMacWorkbench` native multi-table sheets (`CreatePackageTableSheetController`
/// and `RenamePackageTableSheetController`) onto the active macOS host window.
@MainActor
enum FocalMacSheetDialogPresenter {
    static func surfacePalette(for colorScheme: ColorScheme) -> SurfacePalette {
        .preset(colorScheme == .dark ? .yemo : .baici)
    }

    static func roleBadge(for sheet: FocalSheetDescriptor) -> String {
        if sheet.isPrimary { return "主表" }
        if sheet.kind == .contacts { return "通讯录" }
        return sheet.isSyncedTab ? "同步子表" : "子表"
    }

    static func presentCreateSheet(
        colorScheme: ColorScheme,
        onCreate: @escaping (CreatePackageTableRequest) -> Void
    ) {
        guard let parent = resolveHostWindow() else { return }
        let vc = CreatePackageTableSheetController(palette: surfacePalette(for: colorScheme)) { request in
            guard let request else { return }
            onCreate(request)
        }
        present(vc, title: "新建工作表", on: parent)
    }

    static func presentRenameSheet(
        sheet: FocalSheetDescriptor,
        colorScheme: ColorScheme,
        onRename: @escaping (String) -> Void
    ) {
        guard let parent = resolveHostWindow() else { return }
        let vc = RenamePackageTableSheetController(
            currentTitle: sheet.title,
            roleBadge: roleBadge(for: sheet),
            palette: surfacePalette(for: colorScheme)
        ) { newTitle in
            guard let newTitle else { return }
            let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, trimmed != sheet.title else { return }
            onRename(trimmed)
        }
        present(vc, title: "重命名工作表", on: parent)
    }

    private static func resolveHostWindow() -> NSWindow? {
        NSApp.keyWindow ?? NSApp.mainWindow ?? NSApp.windows.first(where: { $0.isVisible && !$0.isSheet })
    }

    private static func present(_ controller: NSViewController, title: String, on parent: NSWindow) {
        let sheetWindow = NSWindow(contentViewController: controller)
        sheetWindow.title = title
        sheetWindow.styleMask = [.titled]
        sheetWindow.isReleasedWhenClosed = false
        parent.beginSheet(sheetWindow) { _ in
            sheetWindow.orderOut(nil)
        }
    }
}

/// Single-task confirmation sheet for deleting a non-primary sheet from `focal.mtable`.
struct FocalMacDeleteSheetConfirmSheet: View {
    @ObservedObject var controller: FocalMacMTableSessionController
    let sheet: FocalSheetDescriptor
    var onDismiss: () -> Void
    @State private var isDeleting = false

    private var rowCount: Int {
        sheet.rowCount ?? controller.sheetState(for: sheet.id)?.rowCount ?? 0
    }

    private var colCount: Int {
        sheet.columnCount ?? controller.sheetState(for: sheet.id)?.schema.columns.count ?? 0
    }

    private var affectedReturnCount: Int {
        controller.returnStack.filter { $0.tableID == sheet.id }.count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: sheet.isPrimary ? "lock.shield.fill" : "trash.circle.fill")
                    .font(.system(size: 32))
                    .foregroundStyle(sheet.isPrimary ? Color.orange : Color.red)
                VStack(alignment: .leading, spacing: 6) {
                    Text(sheet.isPrimary ? "主表受保护，无法删除" : "确认删除工作表『\(sheet.title)』？")
                        .font(.headline)
                    HStack(spacing: 8) {
                        statChip(label: "角色", value: FocalMacSheetDialogPresenter.roleBadge(for: sheet), color: .secondary)
                        statChip(label: "记录", value: "\(rowCount)", color: sheet.isPrimary ? .orange : .red)
                        statChip(label: "列", value: "\(colCount)", color: .blue)
                    }
                }
                Spacer()
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                if sheet.isPrimary {
                    Text("主表承载核心任务数据与 v1 兼容结构，仅支持重命名，不支持删除。")
                        .font(FocalTypography.caption)
                        .foregroundStyle(FocalColorPalette.secondaryText.color)
                } else {
                    Text("将从 focal.mtable 包中移除此工作表及其全部 \(rowCount) 条记录，操作后不可撤销。")
                        .font(FocalTypography.caption)
                        .foregroundStyle(FocalColorPalette.secondaryText.color)
                    if sheet.kind == .contacts {
                        Text("提示：删除通讯录会清空本地人员镜像，不会改写任务表中的原始文本字段。")
                            .font(FocalTypography.caption)
                            .foregroundStyle(.orange)
                    } else if sheet.isSyncedTab {
                        Text("提示：此页签为外部同步子表，删除仅移除当前包内副本。")
                            .font(FocalTypography.caption)
                            .foregroundStyle(.orange)
                    }
                    if affectedReturnCount > 0 {
                        Text("同时将清理 \(affectedReturnCount) 条指向此表的返回导航记录。")
                            .font(FocalTypography.caption)
                            .foregroundStyle(FocalColorPalette.tertiaryText.color)
                    }
                }
            }

            HStack {
                Spacer()
                Button("取消", action: onDismiss)
                    .keyboardShortcut(.cancelAction)
                Button(role: .destructive) {
                    guard !sheet.isPrimary else { return }
                    isDeleting = true
                    Task {
                        _ = await controller.deleteSheet(tableID: sheet.id)
                        isDeleting = false
                        onDismiss()
                    }
                } label: {
                    Text(isDeleting ? "正在删除…" : "确认删除")
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .disabled(sheet.isPrimary || isDeleting)
            }
        }
        .padding(18)
        .frame(width: 440)
    }

    private func statChip(label: String, value: String, color: Color) -> some View {
        HStack(spacing: 4) {
            Text(label).font(FocalTypography.caption).foregroundStyle(.secondary)
            Text(value).font(FocalTypography.caption.monospacedDigit().weight(.semibold)).foregroundStyle(color)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 2)
        .background(Capsule().fill(color.opacity(0.10)))
    }
}

/// Lightweight popover for adding a new person row to `tbl_contacts`.
struct FocalMacNewContactPopover: View {
    @ObservedObject var controller: FocalMacMTableSessionController
    @Binding var isPresented: Bool
    @State private var name = ""
    @State private var handle = ""
    @State private var role = ""
    @State private var dept = ""
    @State private var phone = ""
    @State private var email = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("新建人员（写入 tbl_contacts）")
                .font(FocalTypography.caption.weight(.semibold))
            TextField("姓名（必填）", text: $name).textFieldStyle(.roundedBorder)
            TextField("别名 / 代号（如 @zhangsan）", text: $handle).textFieldStyle(.roundedBorder)
            HStack(spacing: 8) {
                TextField("角色", text: $role).textFieldStyle(.roundedBorder)
                TextField("部门", text: $dept).textFieldStyle(.roundedBorder)
            }
            HStack(spacing: 8) {
                TextField("手机号", text: $phone).textFieldStyle(.roundedBorder)
                TextField("邮箱", text: $email).textFieldStyle(.roundedBorder)
            }
            HStack {
                Spacer()
                Button("取消") { isPresented = false }
                    .keyboardShortcut(.cancelAction)
                Button("创建", action: submit)
                    .buttonStyle(.borderedProminent)
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .frame(width: 280)
        .padding(12)
    }

    private func submit() {
        let payload = (name, handle, role, dept, phone, email)
        isPresented = false
        Task {
            await controller.insertContact(
                name: payload.0, handle: payload.1, role: payload.2,
                dept: payload.3, phone: payload.4, email: payload.5
            )
        }
    }
}

/// Lightweight popover for adding a new record to any generic custom sheet.
struct FocalMacQuickAddGenericRowPopover: View {
    @ObservedObject var controller: FocalMacMTableSessionController
    let sheet: FocalSheetDescriptor
    @Binding var isPresented: Bool
    @State private var primaryValue = ""

    private var primaryColumn: ColumnDefinition {
        let cols = controller.sheetState(for: sheet.id)?.schema.columns ?? []
        return cols.first(where: \.isPrimary)
            ?? cols.first
            ?? ColumnDefinition(id: FocalSheetCatalogDefaults.primaryTitleColumnID, name: "名称", typeID: .text, isPrimary: true)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("新建记录（\(sheet.title)）")
                .font(FocalTypography.caption.weight(.semibold))
            TextField("输入\(primaryColumn.name)…", text: $primaryValue)
                .textFieldStyle(.roundedBorder)
                .frame(width: 240)
                .onSubmit(submit)
            HStack {
                Spacer()
                Button("取消") { isPresented = false }
                    .keyboardShortcut(.cancelAction)
                Button("添加", action: submit)
                    .buttonStyle(.borderedProminent)
                    .disabled(primaryValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(12)
    }

    private func submit() {
        let trimmed = primaryValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let colID = primaryColumn.id
        isPresented = false
        Task {
            _ = await controller.insertTableRow(tableID: sheet.id, rawCells: [colID: trimmed])
        }
    }
}
#endif
