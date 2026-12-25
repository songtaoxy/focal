#if os(macOS)
import FocalCore
import FocalDesign
import SwiftUI

/// Modal sheet creating a Path C project or nested subproject directory with `focal_project.md`.
struct NewProjectSheetView: View {
    @ObservedObject var coordinator: AppCoordinator
    @Environment(\.dismiss) private var dismiss

    @State private var title: String = ""
    @State private var slug: String = ""
    @State private var icon: String = ""
    @State private var isSubmitting: Bool = false
    @FocusState private var titleFocused: Bool

    private var parentPath: String? {
        coordinator.createProjectParentPath.flatMap { $0.isEmpty ? nil : $0 }
    }

    private var previewPath: String {
        let baseSlug = slug.trimmingCharacters(in: .whitespacesAndNewlines)
        let derived = baseSlug.isEmpty ? TaskTreeKeys.slugify(title.trimmingCharacters(in: .whitespacesAndNewlines)) : baseSlug
        let cleanSlug = derived.isEmpty ? "<slug>" : derived
        if let parentPath {
            let prefix = parentPath.hasPrefix("areas/") || parentPath == "areas" ? parentPath : "areas/\(parentPath)"
            return "\(prefix)/\(cleanSlug)/\(ProjectNodeCodec.metaFileName)"
        }
        return "areas/\(cleanSlug)/\(ProjectNodeCodec.metaFileName)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label(parentPath == nil ? "新建顶级项目" : "新建子项目", systemImage: "folder.badge.plus")
                    .font(FocalTypography.sectionHeader)
                    .foregroundStyle(FocalColorPalette.primaryText.color)
                Spacer()
            }

            Form {
                if let parentPath {
                    LabeledContent("父级目录") {
                        Text(parentPath)
                            .font(FocalTypography.caption)
                            .foregroundStyle(FocalColorPalette.secondaryText.color)
                    }
                }
                TextField("项目名称（必填）", text: $title)
                    .focused($titleFocused)
                    .onSubmit { submit() }
                TextField("目录标识 slug（留空自动生成）", text: $slug)
                TextField("图标（可选，如 folder 或 SF Symbol）", text: $icon)
                LabeledContent("将创建") {
                    Text(previewPath)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(FocalColorPalette.tertiaryText.color)
                        .lineLimit(1)
                }
            }
            .formStyle(.grouped)

            HStack {
                Spacer()
                Button("取消") {
                    coordinator.dismissCreateProject()
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button("创建项目") {
                    submit()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSubmitting)
            }
        }
        .padding(18)
        .frame(width: 420)
        .onAppear { titleFocused = true }
    }

    private func submit() {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty, !isSubmitting else { return }
        isSubmitting = true
        let cleanSlug = slug.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanIcon = icon.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            let created = await coordinator.createProject(
                parentPath: parentPath,
                slug: cleanSlug,
                title: trimmedTitle,
                icon: cleanIcon.isEmpty ? nil : cleanIcon
            )
            isSubmitting = false
            if created != nil {
                coordinator.dismissCreateProject()
                dismiss()
            }
        }
    }
}
#endif
