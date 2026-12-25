#if os(macOS)
import FocalCore
import FocalDesign
import SwiftUI

/// Toolbar dropdown toggling base and YAML v2 management columns for the active SmartGrid view.
struct MacColumnPickerMenu: View {
    @ObservedObject var coordinator: AppCoordinator
    @ObservedObject var columnPrefs: SmartGridColumnPreferences
    let isDisabled: Bool

    private var activeViewID: String {
        coordinator.selectedViewSpec?.id ?? "default"
    }

    private var activeBaseColumns: [String] {
        coordinator.selectedViewSpec?.columns ?? []
    }

    var body: some View {
        let viewID = activeViewID
        let baseKeys = activeBaseColumns
        let menuBaseKeys = SmartGridColumnPreferences.menuBaseColumnKeys(including: baseKeys)
        Menu {
            Section("基础列") {
                ForEach(menuBaseKeys, id: \.self) { key in
                    Toggle(isOn: toggleBinding(key: key, viewID: viewID, baseColumns: baseKeys)) {
                        Text(SmartGridColumnRegistry.columnTitle(for: key))
                    }
                    .disabled(SmartGridColumnPreferences.lockedColumnKeys.contains(key.lowercased()))
                }
            }
            Section("管理字段") {
                ForEach(SmartGridColumnRegistry.managementColumnKeys, id: \.self) { key in
                    Toggle(isOn: toggleBinding(key: key, viewID: viewID, baseColumns: baseKeys)) {
                        Text(SmartGridColumnRegistry.columnTitle(for: key))
                    }
                }
            }
            Divider()
            Button("恢复视图默认列") {
                columnPrefs.resetToDefault(viewID: viewID)
            }
            .disabled(!columnPrefs.hasCustomColumns(for: viewID))
        } label: {
            Label("列", systemImage: "tablecells")
        }
        .disabled(isDisabled)
        .help("显示或隐藏表格列（含 22 个 YAML v2 管理字段）")
    }

    private func toggleBinding(key: String, viewID: String, baseColumns: [String]) -> Binding<Bool> {
        Binding(
            get: { columnPrefs.isColumnVisible(key, viewID: viewID, baseColumns: baseColumns) },
            set: { _ in columnPrefs.toggleColumn(key, viewID: viewID, baseColumns: baseColumns) }
        )
    }
}
#endif
