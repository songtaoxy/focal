#if os(macOS)
import Combine
import FocalCore
import FocalDesign
import Foundation
import MTableMacWorkbench
import SwiftUI

/// Persists expanded/collapsed state of each `FocalToolbarCategory` inside the "更多" popover.
@MainActor
final class FocalToolbarMoreExpansionStore: ObservableObject {
    static let shared = FocalToolbarMoreExpansionStore()
    static let userDefaultsKey = "focal.toolbar.more.expandedCategories.v1"
    @Published private(set) var expandedCategories: Set<FocalToolbarCategory>
    private let defaults: UserDefaults
    private let storageKey: String

    init(defaults: UserDefaults = .standard, storageKey: String = FocalToolbarMoreExpansionStore.userDefaultsKey) {
        self.defaults = defaults; self.storageKey = storageKey
        if let saved = defaults.stringArray(forKey: storageKey) {
            self.expandedCategories = Set(saved.compactMap(FocalToolbarCategory.init(rawValue:)))
        } else {
            self.expandedCategories = Set(FocalToolbarCategory.allCases)
        }
    }

    func isExpanded(_ category: FocalToolbarCategory) -> Bool { expandedCategories.contains(category) }

    func setExpanded(_ expanded: Bool, for category: FocalToolbarCategory) {
        if expanded { guard expandedCategories.insert(category).inserted else { return } }
        else { guard expandedCategories.remove(category) != nil else { return } }
        defaults.set(expandedCategories.map(\.rawValue).sorted(), forKey: storageKey)
    }
}

/// Fixed penultimate "更多" toolbar button opening a categorized, collapsible popover
/// containing every toolbar action not currently displayed in the top toolbar.
struct FocalMacToolbarMorePopoverButton: View {
    @ObservedObject var store: FocalToolbarStore
    @ObservedObject private var expansionStore = FocalToolbarMoreExpansionStore.shared
    @ObservedObject var coordinator: AppCoordinator
    @ObservedObject var mtableController: FocalMacMTableSessionController
    @ObservedObject var baselineController: FocalMacBaselineController
    let isShowingMTable: Bool
    let onRunAction: (FocalToolbarItemID) -> Void
    let onExpandSearch: () -> Void
    let onShowStatusMenu: () -> Void
    let onPromptAddColumn: () -> Void
    let onPromptDeleteColumn: () -> Void
    let onOpenViewsManager: () -> Void
    let onOpenSettings: () -> Void

    @State private var isPresented = false

    private var wbState: TableWorkbenchState { mtableController.activeWorkbenchState(for: mtableController.activeTableID) }

    private var hiddenItems: [FocalToolbarItemID] {
        store.orderedItems.filter { item in
            guard item != .more, item != .inspector, item != .settings, !store.isVisible(item) else { return false }
            if requiresMTable(item) && !isShowingMTable { return false }
            if item == .baseline && mtableController.mode != .projectEng { return false }
            return true
        }
    }

    private var hasActiveHiddenState: Bool {
        isShowingMTable && (hiddenItems.contains(where: { activeBadgeText(for: $0) != nil }) || !wbState.effectiveMultiSorts.isEmpty)
    }

    private var hasAnyQueryState: Bool {
        isShowingMTable && (!wbState.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !wbState.filterRules.isEmpty || wbState.groupByColumnID != nil
            || !wbState.effectiveMultiSorts.isEmpty || wbState.columnSummaries.values.contains { $0 != .none })
    }

    var body: some View {
        Button { isPresented.toggle() } label: {
            ZStack(alignment: .topTrailing) {
                Image(systemName: "ellipsis.circle").font(.system(size: 16, weight: .regular)).frame(width: 30, height: 26)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(isPresented ? FocalColorPalette.accent.color.opacity(0.18) : Color.clear))
                    .foregroundStyle(isPresented ? FocalColorPalette.accent.color : FocalColorPalette.secondaryText.color)
                if hasActiveHiddenState { Circle().fill(FocalColorPalette.accent.color).frame(width: 7, height: 7).offset(x: -2, y: 2) }
            }.contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel("更多工具")
        .help(hasActiveHiddenState ? "更多工具（包含已激活的筛选、分组、排序或汇总状态）" : "更多工具（按分类展开或折叠）")
        .popover(isPresented: $isPresented, arrowEdge: .bottom) { popoverContent }
    }

    private var popoverContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("更多工具").font(FocalTypography.caption.weight(.semibold))
                Text("(\(hiddenItems.count))").font(FocalTypography.caption.monospacedDigit()).foregroundStyle(.secondary)
                Spacer()
                if hasAnyQueryState {
                    Button("清除查询") { mtableController.clearActiveWorkbenchQuery() }
                        .buttonStyle(.plain).font(FocalTypography.caption).foregroundStyle(FocalColorPalette.accent.color)
                }
            }.padding(.horizontal, 12).padding(.vertical, 9)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    if hiddenItems.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("全部工具均已在顶栏显示").font(FocalTypography.caption.weight(.medium)).foregroundStyle(.secondary)
                            Text("可在「设置 → 工具栏」中隐藏低频项目以收拢到此处。").font(.caption2).foregroundStyle(.tertiary)
                        }.padding(8)
                    } else {
                        ForEach(FocalToolbarCategory.allCases) { category in
                            let items = hiddenItems.filter { $0.category == category }
                            if !items.isEmpty { categorySection(category, items: items) }
                        }
                    }
                    if isShowingMTable {
                        Divider().padding(.vertical, 2)
                        tableMaintenanceSection
                    }
                }.padding(10)
            }.frame(maxHeight: 440)
            Divider()
            HStack {
                Button { isPresented = false; onOpenSettings() } label: {
                    Label("自定义工具栏…", systemImage: "slider.horizontal.3").font(FocalTypography.caption)
                }.buttonStyle(.plain).foregroundStyle(FocalColorPalette.secondaryText.color)
                Spacer()
            }.padding(.horizontal, 12).padding(.vertical, 8)
        }.frame(width: 280)
    }

    private func categorySection(_ category: FocalToolbarCategory, items: [FocalToolbarItemID]) -> some View {
        let hasBadge = items.contains { activeBadgeText(for: $0) != nil }
        return DisclosureGroup(isExpanded: Binding(get: { expansionStore.isExpanded(category) }, set: { expansionStore.setExpanded($0, for: category) })) {
            VStack(alignment: .leading, spacing: 2) { ForEach(items) { itemRow($0) } }.padding(.top, 2)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: category.iconName).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                Text(category.title).font(FocalTypography.caption.weight(.semibold)).foregroundStyle(.primary)
                if hasBadge { Circle().fill(FocalColorPalette.accent.color).frame(width: 6, height: 6) }
                Spacer()
                Text("\(items.count)").font(.caption2.monospacedDigit()).foregroundStyle(.tertiary)
            }
        }
    }

    private func itemRow(_ item: FocalToolbarItemID) -> some View {
        let badge = activeBadgeText(for: item)
        let disabled = isItemDisabled(item)
        return Button {
            isPresented = false
            if item == .search { onExpandSearch() } else { onRunAction(item) }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: item.iconName).font(.system(size: 12, weight: .medium)).frame(width: 18)
                    .foregroundStyle(badge != nil ? FocalColorPalette.accent.color : FocalColorPalette.secondaryText.color)
                Text(item.title).font(FocalTypography.caption).foregroundStyle(disabled ? .tertiary : .primary)
                Spacer()
                if let badge {
                    Text(badge).font(.caption2.weight(.medium)).foregroundStyle(FocalColorPalette.accent.color)
                        .padding(.horizontal, 6).padding(.vertical, 1)
                        .background(Capsule().fill(FocalColorPalette.accent.color.opacity(0.14)))
                }
            }.padding(.horizontal, 8).padding(.vertical, 5).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(disabled).help(item.helpText)
    }

    private var tableMaintenanceSection: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("排序与字段维护").font(.caption2.weight(.medium)).foregroundStyle(.tertiary).padding(.horizontal, 8)
            maintenanceButton("排序与状态…", icon: "arrow.up.arrow.down.circle", badge: wbState.effectiveMultiSorts.isEmpty ? nil : "\(wbState.effectiveMultiSorts.count)", action: onShowStatusMenu)
            maintenanceButton("新增字段…", icon: "plus.rectangle.on.rectangle", action: onPromptAddColumn)
            maintenanceButton("删除自定义字段…", icon: "trash", action: onPromptDeleteColumn)
            maintenanceButton("视图管理…", icon: "square.stack.3d.up", action: onOpenViewsManager)
        }
    }

    private func maintenanceButton(_ title: String, icon: String, badge: String? = nil, action: @escaping () -> Void) -> some View {
        Button { isPresented = false; action() } label: {
            HStack(spacing: 8) {
                Image(systemName: icon).font(.system(size: 11, weight: .medium)).frame(width: 18)
                    .foregroundStyle(badge != nil ? FocalColorPalette.accent.color : FocalColorPalette.secondaryText.color)
                Text(title).font(FocalTypography.caption)
                Spacer()
                if let badge {
                    Text(badge).font(.caption2.weight(.medium)).foregroundStyle(FocalColorPalette.accent.color)
                        .padding(.horizontal, 6).padding(.vertical, 1)
                        .background(Capsule().fill(FocalColorPalette.accent.color.opacity(0.14)))
                }
            }.padding(.horizontal, 8).padding(.vertical, 4).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private func requiresMTable(_ item: FocalToolbarItemID) -> Bool {
        switch item {
        case .search, .filter, .modeSwitcher, .viewSwitcher, .groupBy, .tableStyle, .columnWidth,
             .focusMode, .fields, .stats, .fxSummary, .export, .baseline, .quickTodo, .syncMarkdown: return true
        default: return false
        }
    }

    private func activeBadgeText(for item: FocalToolbarItemID) -> String? {
        guard isShowingMTable else { return nil }
        switch item {
        case .search: return wbState.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : "已搜"
        case .filter: return wbState.filterRules.isEmpty ? nil : "\(wbState.filterRules.count)"
        case .groupBy: return wbState.groupByColumnID == nil ? nil : "已分组"
        case .fxSummary:
            let count = wbState.columnSummaries.values.filter { $0 != .none }.count
            return count == 0 ? nil : "\(count)"
        case .focusMode: return wbState.isFocusMode ? "开启" : nil
        case .baseline: return baselineController.workbenchState.isComparing ? "对比中" : nil
        default: return nil
        }
    }

    private func isItemDisabled(_ item: FocalToolbarItemID) -> Bool {
        switch item {
        case .undo: return !coordinator.canUndo
        case .redo: return !coordinator.canRedo
        case .reindex: return coordinator.isLoading
        case .syncMarkdown: return mtableController.isSyncing
        default: return false
        }
    }
}
#endif
