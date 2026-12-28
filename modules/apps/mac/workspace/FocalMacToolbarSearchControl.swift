#if os(macOS)
import FocalDesign
import SwiftUI

/// Click-to-expand instant search control embedded in the single top toolbar.
struct FocalMacToolbarSearchControl: View {
    @ObservedObject var controller: FocalMacMTableSessionController
    @Environment(\.colorScheme) private var colorScheme
    @Binding var isExpanded: Bool
    @FocusState private var isFieldFocused: Bool

    private var queryBinding: Binding<String> {
        Binding(
            get: { controller.activeWorkbenchState(for: controller.activeTableID).searchQuery },
            set: { next in
                controller.mutateActiveWorkbenchState { state in
                    state.searchQuery = next
                    state.currentPage = 0
                }
            }
        )
    }

    private var hasQuery: Bool {
        !queryBinding.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        if isExpanded || hasQuery {
            HStack(spacing: 4) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                TextField("搜索表格…", text: queryBinding)
                    .textFieldStyle(.plain)
                    .font(FocalTypography.caption)
                    .frame(width: 150)
                    .focused($isFieldFocused)
                    .onExitCommand { clearAndCollapse() }
                Button(action: clearAndCollapse) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .help("清除并收起搜索")
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(FocalColorPalette.surface(for: .tier1, scheme: colorScheme).opacity(0.85))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(Color.primary.opacity(0.14), lineWidth: 0.75))
            )
            .onAppear { isFieldFocused = true }
        } else {
            Button {
                isExpanded = true
                isFieldFocused = true
            } label: {
                Label("搜索", systemImage: "magnifyingglass")
            }
            .buttonStyle(.borderless)
            .help("展开即时搜索框过滤当前表格记录")
        }
    }

    private func clearAndCollapse() {
        queryBinding.wrappedValue = ""
        isExpanded = false
    }
}
#endif
