#if os(macOS)
import FocalCore
import FocalDesign
import SwiftUI

/// Left-hand filter, search, and scrollable clip list pane for `ClipVaultView`.
struct ClipVaultListPane: View {
    @ObservedObject var coordinator: AppCoordinator
    @Binding var filter: ClipArchiveFilter
    @Binding var searchText: String
    @Binding var selectedRelativePath: String?
    let filteredItems: [ClipVaultItem]
    let archivedCount: Int
    let selectedItem: ClipVaultItem?
    let onChooseFolder: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 8) {
            Picker("筛选", selection: $filter) {
                Text("待分拣 (\(coordinator.clipVaultPendingCount))").tag(ClipArchiveFilter.pending)
                Text("已归档 (\(archivedCount))").tag(ClipArchiveFilter.archived)
                Text("全部 (\(coordinator.clipVaultItems.count))").tag(ClipArchiveFilter.all)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 10)
            .padding(.top, 10)

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11))
                    .foregroundStyle(FocalColorPalette.tertiaryText.color)
                TextField("搜索标题、原文、标签或来源…", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(FocalTypography.caption)
                if !searchText.isEmpty {
                    Button { searchText = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(FocalColorPalette.tertiaryText.color)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: FocalSurfaceTokens.pillCornerRadius, style: .continuous)
                    .fill(FocalColorPalette.surface(for: .tier1, scheme: colorScheme))
            )
            .padding(.horizontal, 10)

            if coordinator.clipVaultLoading && coordinator.clipVaultItems.isEmpty {
                Spacer()
                ProgressView("正在扫描摘录…").controlSize(.small)
                Spacer()
            } else if filteredItems.isEmpty {
                emptyListPlaceholder
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(filteredItems) { item in
                            clipRow(item)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 10)
                }
            }
        }
        .background(FocalColorPalette.surface(for: .tier0, scheme: colorScheme))
    }

    private func clipRow(_ item: ClipVaultItem) -> some View {
        let isSelected = selectedItem?.relativePath == item.relativePath
        return Button {
            selectedRelativePath = item.relativePath
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    if item.isArchived {
                        Image(systemName: "archivebox")
                            .font(.system(size: 10))
                            .foregroundStyle(FocalColorPalette.tertiaryText.color)
                    }
                    Text(item.title)
                        .font(isSelected ? FocalTypography.bodyMedium : FocalTypography.body)
                        .foregroundStyle(isSelected ? FocalColorPalette.accent.color : FocalColorPalette.primaryText.color)
                        .lineLimit(1)
                    Spacer()
                }
                if !item.previewSnippet.isEmpty {
                    Text(item.previewSnippet)
                        .font(FocalTypography.caption)
                        .foregroundStyle(FocalColorPalette.secondaryText.color)
                        .lineLimit(2)
                }
                HStack(spacing: 6) {
                    Text(item.sourceLabel)
                        .font(FocalTypography.numericMicro)
                        .foregroundStyle(FocalColorPalette.tertiaryText.color)
                    if !item.tags.isEmpty {
                        Text(item.tags.prefix(2).map { "#\($0)" }.joined(separator: " "))
                            .font(FocalTypography.numericMicro)
                            .foregroundStyle(FocalColorPalette.accent.color.opacity(0.85))
                            .lineLimit(1)
                    }
                    Spacer()
                    Text(item.sortDate, style: .date)
                        .font(FocalTypography.numericMicro)
                        .foregroundStyle(FocalColorPalette.tertiaryText.color)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(
                        isSelected
                            ? FocalColorPalette.accent.color.opacity(colorScheme == .dark ? 0.16 : 0.10)
                            : FocalColorPalette.surface(for: .tier1, scheme: colorScheme).opacity(0.5)
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var emptyListPlaceholder: some View {
        VStack(spacing: 10) {
            Spacer()
            Image(systemName: "tray")
                .font(.system(size: 26))
                .foregroundStyle(FocalColorPalette.tertiaryText.color)
            Text(searchText.isEmpty ? "当前筛选下暂无摘录" : "没有匹配的摘录")
                .font(FocalTypography.bodyMedium)
                .foregroundStyle(FocalColorPalette.secondaryText.color)
            Text("请确保 FocaliOS 与 FocalMac 指向同一个 iCloud Drive 摘录目录。")
                .font(FocalTypography.caption)
                .foregroundStyle(FocalColorPalette.tertiaryText.color)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 18)
            Button("绑定摘录目录…") { onChooseFolder() }
                .buttonStyle(.bordered).controlSize(.small)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }
}
#endif
