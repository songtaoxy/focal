#if os(macOS)
import SwiftUI
import UniformTypeIdentifiers

private struct FocalToolbarDropTarget: Equatable {
    let item: FocalToolbarItemID
    let insertAfter: Bool
}

/// Native `.formStyle(.grouped)` Settings pane organizing Focal's unified toolbar by category.
struct FocalToolbarSettingsPane: View {
    @ObservedObject var store: FocalToolbarStore
    @State private var draggingItem: FocalToolbarItemID?
    @State private var dropTarget: FocalToolbarDropTarget?

    var body: some View {
        Form {
            presetSection
            ForEach(FocalToolbarCategory.allCases) { category in
                categorySection(category)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("工具栏")
    }

    private var presetSection: some View {
        Section {
            HStack(spacing: 10) {
                Text("顶栏直达 \(store.visibleCount) / \(store.totalCount) · 更多 \(store.overflowCount)")
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer()
                Button("全部显示") { store.applyAllVisible() }
                Button("精简模式") { store.applyCompactPreset() }
                Button("恢复默认") { store.resetToDefault() }
            }
            .padding(.vertical, 2)
        } header: {
            Text("工具栏预设")
        } footer: {
            Text("默认仅在顶栏保留搜索、筛选、视图切换、新建任务、设置，以及固定倒数第二「更多 •••」与最右「记录详情」，其余归入更多。改动即时生效。")
        }
    }

    private func categorySection(_ category: FocalToolbarCategory) -> some View {
        let items = store.items(in: category)
        let visibleInCat = store.visibleItems(in: category).count
        return Section {
            ForEach(items) { item in
                toolbarRow(item)
                    .opacity(draggingItem == item ? 0.45 : 1.0)
                    .overlay(alignment: .top) {
                        if dropTarget == FocalToolbarDropTarget(item: item, insertAfter: false) {
                            insertionLine
                        }
                    }
                    .overlay(alignment: .bottom) {
                        if dropTarget == FocalToolbarDropTarget(item: item, insertAfter: true) {
                            insertionLine
                        }
                    }
                    .onDrop(
                        of: [.text],
                        delegate: FocalToolbarRowDropDelegate(
                            targetItem: item,
                            store: store,
                            draggingItem: $draggingItem,
                            dropTarget: $dropTarget
                        )
                    )
                    .contextMenu {
                        reorderMenuItems(for: item)
                    }
            }
        } header: {
            HStack(spacing: 8) {
                Label(category.title, systemImage: category.iconName)
                    .font(.subheadline.weight(.semibold))
                Text("\(visibleInCat)/\(items.count)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer()
                Button("全显") { store.setCategoryVisible(true, for: category) }
                    .buttonStyle(.borderless)
                    .font(.caption)
                    .disabled(!store.canShowAll(in: category))
                Button("收归更多") { store.setCategoryVisible(false, for: category) }
                    .buttonStyle(.borderless)
                    .font(.caption)
                    .disabled(!store.canHideAll(in: category))
            }
        } footer: {
            if category == FocalToolbarCategory.allCases.last {
                Text("拖动左侧手柄或用快捷菜单排序；「设置」与「更多」不可隐藏，「更多」固定倒数第二，「记录详情」默认最右。")
            } else {
                Text(category.summary)
            }
        }
    }

    private func toolbarRow(_ item: FocalToolbarItemID) -> some View {
        HStack(spacing: 10) {
            dragHandle(for: item)

            ZStack {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(Color.secondary.opacity(0.12))
                Image(systemName: item.iconName)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.primary)
            }
            .frame(width: 24, height: 24)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(item.title)
                        .font(.body)
                    if item.isLockedVisible {
                        badge("必需", tint: .accentColor)
                            .help("必需入口，不可从顶栏隐藏")
                    }
                    if item.isPinnedSecondToLast {
                        badge("固定倒数第二", tint: .orange)
                            .help("固定停靠在最右检查器之前")
                    }
                    if item.isDefaultRightmost {
                        badge("默认最右", tint: .secondary)
                            .help("默认锚定在顶栏最右侧")
                    }
                }
                Text(item.helpText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            Menu {
                reorderMenuItems(for: item)
            } label: {
                Image(systemName: "arrow.up.arrow.down")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(item.isReorderable ? .secondary : .quaternary)
                    .frame(width: 22, height: 22)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .disabled(!item.isReorderable)
            .help(item.isReorderable ? "调整「\(item.title)」位置" : "锚定入口位置固定")
            .accessibilityLabel("调整\(item.title)顺序")

            Toggle(
                "显示\(item.title)",
                isOn: Binding(
                    get: { store.isVisible(item) },
                    set: { store.setVisible($0, for: item) }
                )
            )
            .toggleStyle(.switch)
            .labelsHidden()
            .disabled(item.isLockedVisible)
            .help(item.isLockedVisible ? "必需入口，不可隐藏" : "开启显示在顶栏，关闭收归「更多 •••」")
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private func dragHandle(for item: FocalToolbarItemID) -> some View {
        if item.isReorderable {
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.tertiary)
                .frame(width: 18, height: 24)
                .contentShape(Rectangle())
                .help("拖动调整顺序")
                .onDrag {
                    draggingItem = item
                    return NSItemProvider(object: item.rawValue as NSString)
                }
        } else {
            Image(systemName: "pin.fill")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.tertiary)
                .frame(width: 18, height: 24)
                .help("锚定入口位置固定")
        }
    }

    @ViewBuilder
    private func reorderMenuItems(for item: FocalToolbarItemID) -> some View {
        Button("上移") { store.moveUp(item) }
            .disabled(!store.canMoveUp(item))
        Button("下移") { store.moveDown(item) }
            .disabled(!store.canMoveDown(item))
        Divider()
        Button("移到最前") { store.moveToFront(item) }
            .disabled(!store.canMoveUp(item))
        Button("移到最后") { store.moveToBack(item) }
            .disabled(!store.canMoveDown(item))
    }

    private func badge(_ text: String, tint: Color) -> some View {
        Text(text)
            .font(.caption2.weight(.medium))
            .foregroundStyle(tint)
            .padding(.horizontal, 6)
            .padding(.vertical, 1.5)
            .background(Capsule(style: .continuous).fill(tint.opacity(0.14)))
    }

    private var insertionLine: some View {
        HStack(spacing: 0) {
            Circle().fill(Color.accentColor).frame(width: 6, height: 6)
            Rectangle().fill(Color.accentColor).frame(height: 2)
        }
        .allowsHitTesting(false)
    }
}

private struct FocalToolbarRowDropDelegate: DropDelegate {
    let targetItem: FocalToolbarItemID
    let store: FocalToolbarStore
    @Binding var draggingItem: FocalToolbarItemID?
    @Binding var dropTarget: FocalToolbarDropTarget?

    private static let estimatedRowHeight: CGFloat = 40

    func validateDrop(info: DropInfo) -> Bool {
        draggingItem?.isReorderable == true && targetItem.isReorderable
    }

    func dropEntered(info: DropInfo) { updateTarget(info: info) }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        updateTarget(info: info)
        guard let source = draggingItem, source.isReorderable, targetItem.isReorderable, source != targetItem else {
            return DropProposal(operation: .cancel)
        }
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) {
        if dropTarget?.item == targetItem { dropTarget = nil }
    }

    func performDrop(info: DropInfo) -> Bool {
        let source = draggingItem
        let target = dropTarget
        draggingItem = nil
        dropTarget = nil
        guard let source, source.isReorderable, targetItem.isReorderable, source != targetItem else { return false }
        let insertAfter = target?.item == targetItem ? target!.insertAfter : (info.location.y >= Self.estimatedRowHeight / 2)
        store.moveItem(source, to: targetItem, insertAfter: insertAfter)
        return true
    }

    private func updateTarget(info: DropInfo) {
        guard let draggingItem, draggingItem.isReorderable, targetItem.isReorderable, draggingItem != targetItem else {
            dropTarget = nil
            return
        }
        let next = FocalToolbarDropTarget(item: targetItem, insertAfter: info.location.y >= Self.estimatedRowHeight / 2)
        if dropTarget != next { dropTarget = next }
    }
}
#endif
