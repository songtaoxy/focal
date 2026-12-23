#if os(iOS)
import FocalCore
import FocalDesign
import SwiftUI
import UniformTypeIdentifiers

/// Full-featured iPhone Markdown clip composer sheet aligned 1:1 with `desktop-clip-md`
/// (Markdown/Plain toggle, thoughts, tags, directory mode, duplicate override, iCloud folder binding).
struct iOSClipCaptureSheet: View {
    @ObservedObject var controller: iOSClipCapsuleController
    @ObservedObject var coordinator: AppCoordinator

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @FocusState private var isThoughtFocused: Bool

    @State private var draft: ClipDraftRequest = ClipDraftRequest(markdownExcerpt: "")
    @State private var alsoCreateInboxTask: Bool = false
    @State private var previewPath: String = "clip.md"
    @State private var duplicateMatch: ClipDuplicateMatch?
    @State private var errorMessage: String?
    @State private var isBindingICloudFolder: Bool = false
    @State private var isSaving: Bool = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    iOSClipStorageHeaderCard(
                        controller: controller,
                        previewPath: previewPath,
                        onSelectFolder: { isBindingICloudFolder = true }
                    )
                    if let dup = duplicateMatch {
                        iOSClipDuplicateWarningCard(match: dup) {
                            Task { await save(allowDuplicate: true) }
                        }
                    }
                    if let errorMessage {
                        SurfaceCard(tier: .tier2, padding: 10) {
                            Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                                .font(FocalTypography.caption)
                                .foregroundStyle(FocalColorPalette.statusBlocked.color)
                        }
                    }
                    thoughtCard
                    excerptCard
                    iOSClipMetadataOptionsCard(
                        draft: $draft,
                        alsoCreateInboxTask: $alsoCreateInboxTask,
                        canMirrorToInbox: coordinator.activeSession != nil
                    )
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(FocalColorPalette.surface(for: .tier0, scheme: colorScheme))
            .navigationTitle("摘录至 iCloud (.md)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isSaving ? "保存中…" : "保存 MD") {
                        Task { await save(allowDuplicate: false) }
                    }
                    .fontWeight(.semibold)
                    .disabled(isSaving || draft.activeExcerpt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .fileImporter(
                isPresented: $isBindingICloudFolder,
                allowedContentTypes: [.folder],
                allowsMultipleSelection: false
            ) { result in
                guard case .success(let urls) = result, let folderURL = urls.first else { return }
                Task { await bindFolder(folderURL) }
            }
            .onAppear {
                draft = controller.composerDraft
                alsoCreateInboxTask = controller.settings.alsoCreateInboxTask
                isThoughtFocused = true
                Task { await refreshPreviewPath() }
            }
            .onChange(of: draft.title) { _, _ in Task { await refreshPreviewPath() } }
            .onChange(of: draft.dirMode) { _, _ in Task { await refreshPreviewPath() } }
            .onChange(of: draft.site) { _, _ in Task { await refreshPreviewPath() } }
        }
    }

    private var thoughtCard: some View {
        SurfaceCard(tier: .tier1, padding: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Label("感想 (## 感想)", systemImage: "lightbulb.fill")
                    .font(FocalTypography.caption)
                    .foregroundStyle(FocalColorPalette.accent.color)
                TextField("写下为什么这段内容重要（可选）…", text: $draft.thought, axis: .vertical)
                    .font(FocalTypography.body)
                    .lineLimit(2...5)
                    .focused($isThoughtFocused)
            }
        }
    }

    private var excerptCard: some View {
        SurfaceCard(tier: .tier1, padding: 12) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("摘录正文")
                        .font(FocalTypography.caption)
                        .foregroundStyle(FocalColorPalette.secondaryText.color)
                    Spacer()
                    Picker("格式", selection: $draft.formatMode) {
                        ForEach(ClipFormatMode.allCases, id: \.self) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 156)
                }

                TextEditor(text: draft.formatMode == .markdown ? $draft.markdownExcerpt : $draft.plainTextExcerpt)
                    .font(FocalTypography.body)
                    .frame(minHeight: 130, maxHeight: 220)
                    .scrollContentBackground(.hidden)

                HStack {
                    BorderlessPill(
                        text: ClipSelectionType.classify(draft.activeExcerpt).displayName,
                        tint: FocalColorPalette.secondaryText.color
                    )
                    Spacer()
                    Text("\(draft.activeExcerpt.count) 字")
                        .font(FocalTypography.caption.monospacedDigit())
                        .foregroundStyle(FocalColorPalette.tertiaryText.color)
                }
            }
        }
    }

    private func refreshPreviewPath() async {
        previewPath = await ClipVaultService.shared.previewTargetRelativePath(for: draft)
    }

    private func bindFolder(_ folderURL: URL) async {
        do {
            let loc = try await ClipVaultService.shared.bindCustomICloudFolder(folderURL)
            controller.storageLocation = loc
            await refreshPreviewPath()
            FocalHaptics.play(.statusDone)
        } catch {
            errorMessage = error.localizedDescription
            FocalHaptics.play(.warning)
        }
    }

    private func save(allowDuplicate: Bool) async {
        isSaving = true
        errorMessage = nil
        var updatedSettings = controller.settings
        updatedSettings.dirMode = draft.dirMode
        updatedSettings.quoteExcerpt = draft.quoteExcerpt
        updatedSettings.preferredFormat = draft.formatMode
        updatedSettings.alsoCreateInboxTask = alsoCreateInboxTask
        await ClipVaultService.shared.saveSettings(updatedSettings)
        controller.settings = updatedSettings

        do {
            let outcome = try await ClipVaultService.shared.saveClip(
                draft,
                allowDuplicateOverride: allowDuplicate
            )
            if alsoCreateInboxTask {
                _ = await coordinator.createInboxTaskFromClip(
                    outcome: outcome,
                    excerpt: draft.activeExcerpt,
                    thought: draft.thought,
                    tagsRaw: draft.tags,
                    sourceURL: draft.sourceUrl
                )
            }
            FocalHaptics.play(.statusDone)
            await FocalClipReadingSession.recordSavedClip(filename: outcome.finalFilename)
            withAnimation(FocalSprings.snappy) {
                controller.phase = .saved(outcome)
            }
            isSaving = false
            dismiss()
        } catch let err as ClipVaultServiceError {
            isSaving = false
            if case .duplicateDetected(let match) = err {
                duplicateMatch = match
                FocalHaptics.play(.warning)
            } else {
                errorMessage = err.localizedDescription
                FocalHaptics.play(.warning)
            }
        } catch {
            isSaving = false
            errorMessage = error.localizedDescription
            FocalHaptics.play(.warning)
        }
    }
}
#endif
