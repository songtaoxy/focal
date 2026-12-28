#if os(macOS)
import SwiftUI
import UniformTypeIdentifiers

private struct FocalToolbarDropTarget: Equatable {
    let item: FocalToolbarItemID
    let insertAfter: Bool
}

/// Native `.formStyle(.grouped)` Settings pane for customizing Focal's single top toolbar.
struct FocalToolbarSettingsPane: View {
    @ObservedObject var store: FocalToolbarStore
    @State private var draggingItem: FocalToolbarItemID?
    @State private var dropTarget: FocalToolbarDropTarget?

    var body: some View {
        Form {
            presetSection
            itemsSection
        }
        .formStyle(.grouped)
        .navigationTitle("工具栏")
    }

    private var presetSection: some View {
        Section {
            HStack(spacing: 10) {
                Text("已显示 \(store.visibleCount) / \(store.totalCount) 项")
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
            Text("「精简模式」仅保留核心高频动作与必备入口；所有更改立即同步到主窗口顶栏。")
        }
    }

    private var itemsSection: some View {
        Section {
            ForEach(store.orderedItems) { item in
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
            Text("项目顺序与显示")
        } footer: {
            Text("拖动左侧手柄或使用快捷菜单调整顶栏顺序；「设置」为必需入口不可隐藏，「记录详情」默认锚定最右。")
        }
    }

    private func toolbarRow(_ item: FocalToolbarItemID) -> some View {
        HStack(spacing: 10) {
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
                            .help("用于随时重新打开设置，不可隐藏")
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
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("调整「\(item.title)」位置")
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
            .help(item.isLockedVisible ? "用于随时重新打开设置，不可隐藏" : "在顶部工具栏显示或隐藏「\(item.title)」")
        }
        .padding(.vertical, 2)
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
            .background(
                Capsule(style: .continuous)
                    .fill(tint.opacity(0.14))
            )
    }

    private var insertionLine: some View {
        HStack(spacing: 0) {
            Circle()
                .fill(Color.accentColor)
                .frame(width: 6, height: 6)
            Rectangle()
                .fill(Color.accentColor)
                .frame(height: 2)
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
        draggingItem != nil
    }

    func dropEntered(info: DropInfo) {
        updateTarget(info: info)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        updateTarget(info: info)
        return DropProposal(operation: draggingItem == targetItem ? .cancel : .move)
    }

    func dropExited(info: DropInfo) {
        if dropTarget?.item == targetItem {
            dropTarget = nil
        }
    }

    func performDrop(info: DropInfo) -> Bool {
        let source = draggingItem
        let target = dropTarget
        draggingItem = nil
        dropTarget = nil
        guard let source, source != targetItem else { return false }
        let insertAfter = target?.item == targetItem ? target!.insertAfter : (info.location.y >= Self.estimatedRowHeight / 2)
        store.moveItem(source, to: targetItem, insertAfter: insertAfter)
        return true
    }

    private func updateTarget(info: DropInfo) {
        guard let draggingItem, draggingItem != targetItem else {
            dropTarget = nil
            return
        }
        let insertAfter = info.location.y >= Self.estimatedRowHeight / 2
        let next = FocalToolbarDropTarget(item: targetItem, insertAfter: insertAfter)
        if dropTarget != next {
            dropTarget = next
        }
    }
}
#endif
