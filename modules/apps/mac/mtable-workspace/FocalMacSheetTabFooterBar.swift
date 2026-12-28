#if os(macOS)
import FocalDesign
import FocalVaultBridge
import SwiftUI

/// Prominent top-toolbar capsule allowing one-click return from `通讯录` to the source task (`⌘[`).
struct FocalMacReturnTaskCapsule: View {
    @ObservedObject var controller: FocalMacMTableSessionController
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        if let target = controller.currentReturnTarget {
            Button {
                controller.returnToSourceTask()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.uturn.backward")
                        .font(FocalTypography.caption.weight(.semibold))
                    Text("返回任务：\(target.taskTitle)")
                        .font(FocalTypography.caption.weight(.semibold))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: 190, alignment: .leading)
                }
                .foregroundStyle(FocalColorPalette.accent.color)
                .padding(.horizontal, 9)
                .padding(.vertical, 3.5)
                .background(
                    Capsule(style: .continuous)
                        .fill(FocalColorPalette.accent.color.opacity(colorScheme == .dark ? 0.24 : 0.14))
                )
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(FocalColorPalette.accent.color.opacity(0.35), lineWidth: 0.75)
                )
            }
            .buttonStyle(.plain)
            .keyboardShortcut("[", modifiers: .command)
            .help("返回任务：\(target.taskTitle) (⌘[)")
        }
    }
}

/// Unified bottom status bar integrating the `任务 | 通讯录` sheet tab capsule on the left
/// with tab-specific metrics, sync status, and a direct `+ 新建人员` entry on the right.
struct FocalMacSheetTabFooterBar: View {
    @ObservedObject var controller: FocalMacMTableSessionController
    var baselineStatusNote: String? = nil
    @Environment(\.colorScheme) private var colorScheme
    @State private var isNewContactOpen = false
    @State private var contactName = ""
    @State private var contactHandle = ""
    @State private var contactRole = ""
    @State private var contactDept = ""
    @State private var contactPhone = ""
    @State private var contactEmail = ""

    var body: some View {
        HStack(spacing: 12) {
            tabSwitcherCapsule
            Divider().frame(height: 14)
            if controller.activeTab == .tasks { tasksMetricsSection } else { contactsMetricsSection }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(FocalColorPalette.surface(for: .tier0, scheme: colorScheme))
    }

    private var tabSwitcherCapsule: some View {
        HStack(spacing: 2) {
            ForEach(FocalMacSheetTab.allCases) { tab in
                let isActive = (controller.activeTab == tab)
                Button {
                    controller.switchTab(tab)
                } label: {
                    Label(tab.title, systemImage: tab.iconName)
                        .font(isActive ? FocalTypography.caption.weight(.semibold) : FocalTypography.caption)
                        .foregroundStyle(isActive ? FocalColorPalette.accent.color : FocalColorPalette.secondaryText.color)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2.5)
                        .background(
                            Capsule(style: .continuous)
                                .fill(isActive ? FocalColorPalette.accent.color.opacity(colorScheme == .dark ? 0.22 : 0.13) : Color.clear)
                        )
                }
                .buttonStyle(.plain)
                .help("切换到\(tab.title)工作表")
            }
        }
        .padding(2)
        .background(
            Capsule(style: .continuous)
                .fill(FocalColorPalette.surface(for: .tier1, scheme: colorScheme))
        )
    }

    @ViewBuilder
    private var tasksMetricsSection: some View {
        let s = controller.summary
        let ratio = max(0, min(1, s.weightedProgress / 100.0))

        metricBadge(label: "总计", value: "\(s.totalCount)", color: FocalColorPalette.secondaryText.color)
        metricBadge(label: "完成", value: "\(s.doneCount)", color: FocalColorPalette.accent.color)
        metricBadge(label: "进行中", value: "\(s.inProgressCount)", color: .blue)
        if s.blockedCount > 0 {
            metricBadge(label: "阻塞", value: "\(s.blockedCount)", color: FocalColorPalette.statusBlocked.color)
        }
        if s.collapsedCount > 0 {
            metricBadge(label: "已折叠", value: "\(s.collapsedCount)", color: FocalColorPalette.tertiaryText.color)
        }
        syncStatusText
        Spacer()
        HStack(spacing: 8) {
            Text("加权进度")
                .font(FocalTypography.caption)
                .foregroundStyle(FocalColorPalette.secondaryText.color)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule(style: .continuous)
                        .fill(FocalColorPalette.surface(for: .tier2, scheme: colorScheme))
                    Capsule(style: .continuous)
                        .fill(FocalColorPalette.accent.color)
                        .frame(width: max(0, geo.size.width * ratio))
                }
            }
            .frame(width: 110, height: 6)
            Text(String(format: "%.0f%%", s.weightedProgress))
                .font(FocalTypography.caption.monospacedDigit().weight(.semibold))
                .foregroundStyle(FocalColorPalette.primaryText.color)
                .frame(minWidth: 34, alignment: .trailing)
        }
        Text("\(controller.mode.visibleColumnIDs.count) 列")
            .font(FocalTypography.caption.monospacedDigit())
            .foregroundStyle(FocalColorPalette.tertiaryText.color)
    }

    @ViewBuilder
    private var contactsMetricsSection: some View {
        let total = controller.contactsList.count
        let active = controller.activeContactsCount

        metricBadge(label: "共", value: "\(total) 人", color: FocalColorPalette.secondaryText.color)
        if active != total {
            metricBadge(label: "启用", value: "\(active)", color: FocalColorPalette.accent.color)
        }
        syncStatusText
        Spacer()
        Button {
            isNewContactOpen = true
        } label: {
            Label("新建人员", systemImage: "plus")
                .font(FocalTypography.caption.weight(.semibold))
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.small)
        .disabled(controller.activeVaultRootURL == nil)
        .help(controller.activeVaultRootURL == nil ? "请先打开工作区" : "在通讯录子表中新增人员")
        .popover(isPresented: $isNewContactOpen, arrowEdge: .top) {
            newContactPopover
        }
        Text("\(FocalMTableSchemaBootstrap.contactsSchema.columns.count) 列")
            .font(FocalTypography.caption.monospacedDigit())
            .foregroundStyle(FocalColorPalette.tertiaryText.color)
    }

    @ViewBuilder
    private var syncStatusText: some View {
        if controller.isSyncing {
            HStack(spacing: 5) {
                ProgressView().controlSize(.mini)
                Text("同步中…")
                    .font(FocalTypography.caption)
                    .foregroundStyle(FocalColorPalette.secondaryText.color)
            }
        } else if let note = controller.lastSyncNote ?? baselineStatusNote {
            Text(note)
                .font(FocalTypography.caption)
                .foregroundStyle(FocalColorPalette.tertiaryText.color)
                .lineLimit(1)
                .truncationMode(.tail)
        }
    }

    private var newContactPopover: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("新建人员（写入 tbl_contacts）")
                .font(FocalTypography.caption.weight(.semibold))
            TextField("姓名（必填）", text: $contactName).textFieldStyle(.roundedBorder)
            TextField("别名 / 代号（如 @zhangsan）", text: $contactHandle).textFieldStyle(.roundedBorder)
            HStack(spacing: 8) {
                TextField("角色", text: $contactRole).textFieldStyle(.roundedBorder)
                TextField("部门", text: $contactDept).textFieldStyle(.roundedBorder)
            }
            HStack(spacing: 8) {
                TextField("手机号", text: $contactPhone).textFieldStyle(.roundedBorder)
                TextField("邮箱", text: $contactEmail).textFieldStyle(.roundedBorder)
            }
            HStack {
                Spacer()
                Button("取消") {
                    resetContactForm()
                    isNewContactOpen = false
                }
                .keyboardShortcut(.cancelAction)
                Button("创建", action: submitNewContact)
                    .buttonStyle(.borderedProminent)
                    .disabled(contactName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .frame(width: 280)
        .padding(12)
    }

    private func submitNewContact() {
        let payload = (contactName, contactHandle, contactRole, contactDept, contactPhone, contactEmail)
        resetContactForm()
        isNewContactOpen = false
        Task {
            await controller.insertContact(
                name: payload.0, handle: payload.1, role: payload.2,
                dept: payload.3, phone: payload.4, email: payload.5
            )
        }
    }

    private func resetContactForm() {
        contactName = ""; contactHandle = ""; contactRole = ""
        contactDept = ""; contactPhone = ""; contactEmail = ""
    }

    private func metricBadge(label: String, value: String, color: Color) -> some View {
        HStack(spacing: 4) {
            Text(label).font(FocalTypography.caption).foregroundStyle(FocalColorPalette.tertiaryText.color)
            Text(value).font(FocalTypography.caption.monospacedDigit().weight(.semibold)).foregroundStyle(color)
        }
    }
}
#endif
