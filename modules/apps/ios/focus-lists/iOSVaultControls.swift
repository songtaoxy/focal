#if os(iOS)
import FocalCore
import FocalDesign
import SwiftUI

/// Compact top-bar Vault quick-switcher and project creation menu for iOS Focus Lists.
struct iOSVaultToolbarMenu: View {
    @ObservedObject var coordinator: AppCoordinator
    let onOpenFolder: () -> Void
    let onCreateProject: () -> Void

    var body: some View {
        Menu {
            if !coordinator.registeredVaults.isEmpty {
                Section("切换 Vault") {
                    ForEach(coordinator.registeredVaults) { vault in
                        Button {
                            FocalHaptics.playSelectionTick()
                            Task { await coordinator.switchVault(id: vault.id) }
                        } label: {
                            if vault.id == coordinator.activeVault?.id {
                                Label(vault.name, systemImage: "checkmark")
                            } else {
                                Text(vault.name)
                            }
                        }
                    }
                }
            }

            if coordinator.activeSpace != nil {
                Section("项目与索引") {
                    Button {
                        FocalHaptics.playSelectionTick()
                        onCreateProject()
                    } label: {
                        Label("新建项目（focal_project.md）", systemImage: "folder.badge.plus")
                    }
                    Button {
                        FocalHaptics.playSelectionTick()
                        Task { await coordinator.refreshWorkspaceOnForeground() }
                    } label: {
                        Label("刷新仓库索引", systemImage: "arrow.clockwise")
                    }
                }
            }

            Button {
                FocalHaptics.playSelectionTick()
                onOpenFolder()
            } label: {
                Label("打开/切换目录…", systemImage: "folder")
            }
        } label: {
            Image(systemName: "externaldrive.badge.gearshape")
        }
        .accessibilityLabel("Vault 与项目管理")
    }
}

/// Native iOS sheet creating a `focal_project.md` project directory inside the active Vault.
struct iOSNewProjectSheet: View {
    @ObservedObject var coordinator: AppCoordinator
    @Environment(\.dismiss) private var dismiss

    @State private var title: String = ""
    @State private var slug: String = ""
    @State private var isSubmitting: Bool = false

    private var previewPath: String {
        let trimmedSlug = slug.trimmingCharacters(in: .whitespacesAndNewlines)
        let derived = trimmedSlug.isEmpty ? TaskTreeKeys.slugify(title.trimmingCharacters(in: .whitespacesAndNewlines)) : trimmedSlug
        let finalSlug = derived.isEmpty ? "<slug>" : derived
        return "areas/\(finalSlug)/\(ProjectNodeCodec.metaFileName)"
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("项目信息") {
                    TextField("项目名称（必填）", text: $title)
                    TextField("目录标识 slug（留空自动生成）", text: $slug)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                Section("写入位置") {
                    Text(previewPath)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("新建项目")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("创建") { submit() }
                        .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSubmitting)
                }
            }
        }
    }

    private func submit() {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty, !isSubmitting else { return }
        isSubmitting = true
        let cleanSlug = slug.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            let created = await coordinator.createProject(parentPath: nil, slug: cleanSlug, title: trimmedTitle)
            isSubmitting = false
            if created != nil { dismiss() }
        }
    }
}
#endif
