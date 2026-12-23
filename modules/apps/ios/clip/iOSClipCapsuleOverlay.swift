#if os(iOS)
import FocalCore
import FocalDesign
import SwiftUI

/// Fluid thumb-zone floating capsule pill matching `desktop-clip-md` `SelectionPopoverPillView`
/// and Focal's Craft 3-tier optical surface specification (`CHARTER.md §5`).
struct iOSClipCapsuleView: View {
    @ObservedObject var controller: iOSClipCapsuleController
    @ObservedObject var coordinator: AppCoordinator
    @ObservedObject var wakeDetector: PasteboardWakeDetector
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        if controller.phase != .hidden {
            capsuleContent
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(
                    Capsule(style: .continuous)
                        .fill(.ultraThinMaterial)
                        .overlay(
                            Capsule(style: .continuous)
                                .fill(FocalColorPalette.surface(for: .tier2, scheme: colorScheme).opacity(0.82))
                        )
                )
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(
                            Color.white.opacity(colorScheme == .dark ? 0.16 : 0.35),
                            lineWidth: FocalSurfaceTokens.darkTopHairlineWidth
                        )
                )
                .shadow(color: .black.opacity(colorScheme == .dark ? 0.36 : 0.15), radius: 14, x: 0, y: 6)
                .transition(.move(edge: .bottom).combined(with: .opacity).combined(with: .scale(scale: 0.92)))
        }
    }

    @ViewBuilder
    private var capsuleContent: some View {
        switch controller.phase {
        case .hidden:
            EmptyView()

        case .ready:
            HStack(spacing: 10) {
                Image(systemName: "doc.on.clipboard.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(FocalColorPalette.accent.color)

                Text("摘录至 iCloud")
                    .font(FocalTypography.bodyMedium)
                    .foregroundStyle(FocalColorPalette.primaryText.color)
                    .lineLimit(1)

                Button {
                    FocalHaptics.play(.softImpact)
                    Task {
                        await controller.quickSaveFromClipboard(
                            coordinator: coordinator,
                            wakeDetector: wakeDetector
                        )
                    }
                } label: {
                    Text("一键存 MD")
                        .font(FocalTypography.caption)
                        .fontWeight(.semibold)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Capsule(style: .continuous).fill(FocalColorPalette.accent.color))
                }
                .buttonStyle(.plain)

                Button {
                    FocalHaptics.playSelectionTick()
                    Task { await controller.openComposerFromClipboard(wakeDetector: wakeDetector) }
                } label: {
                    Label("感想", systemImage: "square.and.pencil")
                        .font(FocalTypography.caption)
                        .foregroundStyle(FocalColorPalette.primaryText.color)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(
                            Capsule(style: .continuous)
                                .fill(FocalColorPalette.surface(for: .tier1, scheme: colorScheme))
                        )
                }
                .buttonStyle(.plain)

                dismissIconButton
            }

        case .saving:
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text("正在写入 iCloud Markdown…")
                    .font(FocalTypography.caption)
                    .foregroundStyle(FocalColorPalette.primaryText.color)
            }

        case .saved(let outcome):
            HStack(spacing: 8) {
                Image(systemName: "checkmark.icloud.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(FocalColorPalette.statusDone.color)

                VStack(alignment: .leading, spacing: 1) {
                    Text(outcome.isICloudBacked ? "已存入 iCloud Drive" : "已保存 Markdown")
                        .font(FocalTypography.caption)
                        .fontWeight(.semibold)
                        .foregroundStyle(FocalColorPalette.primaryText.color)
                    Text(outcome.relativePath)
                        .font(FocalTypography.caption.monospacedDigit())
                        .foregroundStyle(FocalColorPalette.secondaryText.color)
                        .lineLimit(1)
                }

                dismissIconButton
            }

        case .duplicate(let match, let pendingReq):
            HStack(spacing: 8) {
                Image(systemName: "doc.on.doc.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(FocalColorPalette.statusBlocked.color)

                Text("已存在：\(match.entry.title)")
                    .font(FocalTypography.caption)
                    .foregroundStyle(FocalColorPalette.primaryText.color)
                    .lineLimit(1)

                Button("仍要另存") {
                    FocalHaptics.play(.softImpact)
                    Task {
                        await controller.retryDuplicateSave(
                            request: pendingReq,
                            coordinator: coordinator,
                            wakeDetector: wakeDetector
                        )
                    }
                }
                .font(FocalTypography.caption)
                .fontWeight(.semibold)
                .foregroundStyle(FocalColorPalette.accent.color)
                .buttonStyle(.plain)

                dismissIconButton
            }

        case .failed(let message):
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(FocalColorPalette.statusBlocked.color)
                Text(message)
                    .font(FocalTypography.caption)
                    .foregroundStyle(FocalColorPalette.primaryText.color)
                    .lineLimit(1)
                dismissIconButton
            }
        }
    }

    private var dismissIconButton: some View {
        Button {
            FocalHaptics.playSelectionTick()
            controller.dismissCapsule(wakeDetector: wakeDetector)
        } label: {
            Image(systemName: "xmark")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(FocalColorPalette.tertiaryText.color)
                .frame(width: 22, height: 22)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("关闭摘录胶囊")
    }
}

/// Attaches the thumb-zone floating clip capsule, composer sheet, and `focal://clip` route listener.
private struct iOSClipCapsuleModifier: ViewModifier {
    @ObservedObject var coordinator: AppCoordinator
    @ObservedObject var wakeDetector: PasteboardWakeDetector
    @ObservedObject var clipController: iOSClipCapsuleController

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottomLeading) {
                iOSClipCapsuleView(
                    controller: clipController,
                    coordinator: coordinator,
                    wakeDetector: wakeDetector
                )
                .padding(.leading, 16)
                .padding(.trailing, 84)
                .padding(.bottom, 26)
            }
            .sheet(isPresented: $clipController.isComposerPresented) {
                iOSClipCaptureSheet(
                    controller: clipController,
                    coordinator: coordinator
                )
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }
            .onChange(of: wakeDetector.pendingSignal) { _, newSignal in
                clipController.handleWakeSignal(newSignal)
            }
            .onChange(of: coordinator.pendingClipRoute) { _, newRoute in
                guard newRoute != nil, let consumed = coordinator.consumePendingClipRoute() else { return }
                Task {
                    await clipController.handleDeepLinkRequest(
                        consumed,
                        coordinator: coordinator,
                        wakeDetector: wakeDetector
                    )
                }
            }
    }
}

extension View {
    func iosClipCapsuleOverlay(
        coordinator: AppCoordinator,
        wakeDetector: PasteboardWakeDetector,
        clipController: iOSClipCapsuleController
    ) -> some View {
        modifier(
            iOSClipCapsuleModifier(
                coordinator: coordinator,
                wakeDetector: wakeDetector,
                clipController: clipController
            )
        )
    }
}
#endif
