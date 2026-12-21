#if os(macOS)
import FocalCore
import FocalDesign
import SwiftUI

/// Lightweight floating capture input bar for zero-focus-steal macOS QuickHUD entry.
struct QuickHUDView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var coordinator: AppCoordinator
    @Binding var draftText: String
    let hotKeyHint: String
    let onSubmit: (String) -> Void
    let onDismiss: () -> Void
    let onUndo: () -> Void

    @FocusState private var isInputFocused: Bool

    private var trimmedDraft: String {
        draftText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var detectedPrivacyTokens: [String] {
        let lower = draftText.lowercased()
        var tokens: [String] = []
        if lower.contains("#private") { tokens.append("#private") }
        if lower.contains("@local") { tokens.append("@local") }
        if tokens.isEmpty, SpoolCodec.containsPrivacyMarker(in: draftText) {
            tokens.append("#private")
        }
        return tokens
    }

    private var hasPrivacyFence: Bool {
        !detectedPrivacyTokens.isEmpty
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: FocalSurfaceTokens.cardCornerRadius, style: .continuous)

        VStack(alignment: .leading, spacing: 10) {
            inputRow
            footerRow
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(width: 560)
        .background(
            shape.fill(FocalColorPalette.surface(for: .tier2, scheme: colorScheme))
        )
        .overlay(
            shape.strokeBorder(
                hasPrivacyFence
                    ? FocalColorPalette.privateFence.color.opacity(colorScheme == .dark ? 0.55 : 0.45)
                    : FocalColorPalette.subtleBorder.color.opacity(colorScheme == .dark ? 0.9 : 0.7),
                lineWidth: hasPrivacyFence ? 1.0 : FocalSurfaceTokens.darkTopHairlineWidth
            )
        )
        .clipShape(shape)
        .shadow(color: .black.opacity(colorScheme == .dark ? 0.42 : 0.16), radius: 22, y: 10)
        .onAppear {
            syncPendingDraftIfNeeded()
            isInputFocused = true
        }
        .onChange(of: coordinator.pendingCaptureDraft) { _, newDraft in
            if let newDraft, !newDraft.isEmpty, draftText.isEmpty {
                draftText = newDraft
            }
        }
        .onExitCommand {
            onDismiss()
        }
    }

    private var inputRow: some View {
        HStack(spacing: 10) {
            Image(systemName: hasPrivacyFence ? "lock.shield.fill" : "bolt.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(
                    hasPrivacyFence
                        ? FocalColorPalette.privateFence.color
                        : FocalColorPalette.accent.color
                )

            TextField("快速捕获任务，支持 !p1 @tag #private @local ...", text: $draftText)
                .textFieldStyle(.plain)
                .font(FocalTypography.body)
                .foregroundStyle(FocalColorPalette.primaryText.color)
                .focused($isInputFocused)
                .onSubmit {
                    submitIfNonEmpty()
                }

            Button(action: submitIfNonEmpty) {
                HStack(spacing: 4) {
                    Text("捕获")
                        .font(FocalTypography.pillLabel)
                    Text("⌘↩")
                        .font(FocalTypography.numericMicro)
                }
                .foregroundStyle(trimmedDraft.isEmpty ? FocalColorPalette.tertiaryText.color : Color.white)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: FocalSurfaceTokens.pillCornerRadius, style: .continuous)
                        .fill(
                            trimmedDraft.isEmpty
                                ? FocalColorPalette.subtleBorder.color
                                : FocalColorPalette.accent.color
                        )
                )
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.return, modifiers: .command)
            .disabled(trimmedDraft.isEmpty)
        }
    }

    private var footerRow: some View {
        HStack(spacing: 8) {
            if hasPrivacyFence {
                ForEach(detectedPrivacyTokens, id: \.self) { token in
                    BorderlessPill.tag(token)
                }
                Text("仅本地存储 · 熔断云端同步")
                    .font(FocalTypography.caption)
                    .foregroundStyle(FocalColorPalette.privateFence.color)
            } else {
                Text("默认直入 pendingCaptureDraft")
                    .font(FocalTypography.caption)
                    .foregroundStyle(FocalColorPalette.tertiaryText.color)
            }

            Spacer(minLength: 8)

            if coordinator.canUndo {
                Button(action: onUndo) {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.uturn.backward")
                            .font(.system(size: 10, weight: .semibold))
                        Text(coordinator.undoState.latestUndoLabel ?? "撤销")
                            .font(FocalTypography.caption)
                            .lineLimit(1)
                    }
                    .foregroundStyle(FocalColorPalette.secondaryText.color)
                }
                .buttonStyle(.plain)
                .keyboardShortcut("z", modifiers: .command)
            }

            Text("Esc 收起 · \(hotKeyHint)")
                .font(FocalTypography.numericCaption)
                .foregroundStyle(FocalColorPalette.tertiaryText.color)
        }
    }

    private func syncPendingDraftIfNeeded() {
        if let pending = coordinator.pendingCaptureDraft, !pending.isEmpty, draftText.isEmpty {
            draftText = pending
        }
    }

    private func submitIfNonEmpty() {
        guard !trimmedDraft.isEmpty else { return }
        onSubmit(trimmedDraft)
    }
}
#endif
