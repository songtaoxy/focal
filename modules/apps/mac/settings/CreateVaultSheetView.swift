#if os(macOS)
import AppKit
import FocalCore
import SwiftUI

/// Compact modal sheet for creating a new unified Vault pointing at a local or iCloud folder.
struct CreateVaultSheetView: View {
    @ObservedObject var coordinator: AppCoordinator
    @Environment(\.dismiss) private var dismiss

    @State private var name: String = ""
    @State private var folderURL: URL?
    @State private var clipSubdirectory: String = VaultDescriptor.defaultClipSubdirectory
    @State private var isICloudBacked: Bool = false
    @State private var isCreating: Bool = false

    private var canCreate: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && folderURL != nil && !isCreating
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("新建 Vault", systemImage: "externaldrive.badge.plus")
                .font(.headline)

            Form {
                TextField("Vault 名称（必填）", text: $name)
                LabeledContent("主目录") {
                    HStack(spacing: 8) {
                        Text(folderURL?.path ?? "未选择目录")
                            .font(.caption.monospaced())
                            .foregroundStyle(folderURL == nil ? .secondary : .primary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Button("选择…") { chooseFolder() }
                    }
                }
                TextField("剪藏子目录", text: $clipSubdirectory)
                    .font(.body.monospaced())
                Toggle("位于 iCloud Drive", isOn: $isICloudBacked)
            }
            .formStyle(.grouped)

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("创建并打开") { submit() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(!canCreate)
            }
        }
        .padding(18)
        .frame(width: 440)
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "设为 Vault 主目录"
        if panel.runModal() == .OK, let url = panel.url {
            folderURL = url
            isICloudBacked = url.path.contains("Mobile Documents")
            if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                name = url.lastPathComponent
            }
        }
    }

    private func submit() {
        guard let url = folderURL else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isCreating else { return }
        isCreating = true
        Task {
            let created = await coordinator.createVault(
                name: trimmed,
                primaryFolderURL: url,
                clipSubdirectory: VaultDescriptor.normalizeSubdirectory(clipSubdirectory),
                isICloudBacked: isICloudBacked
            )
            isCreating = false
            if created != nil { dismiss() }
        }
    }
}
#endif
