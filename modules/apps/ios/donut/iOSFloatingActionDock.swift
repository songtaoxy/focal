#if os(iOS)
import DonutKit
import FocalDesign
import SwiftUI

/// Layout, sizing, and scroll-dodge parameters for the iPhone bottom-right dual floating dock.
enum iOSFloatingActionDockLayout {
    static let trailingPadding: CGFloat = 18
    static let bottomPadding: CGFloat = 24
    static let itemSpacing: CGFloat = 10
    static let containerPadding: CGFloat = 4
    static let donutButtonSize: CGFloat = 46
    static let voiceButtonSize: CGFloat = 48
    /// Maximum horizontal footprint (`18 + 48 + 4*2 = 74pt`) stays clear of `iOSClipCapsuleOverlay` (`trailing: 84pt`).
    static let reservedTrailingWidth: CGFloat = trailingPadding + voiceButtonSize + (containerPadding * 2)
    static let idleScale: CGFloat = 1.0
    static let scrollingScale: CGFloat = 0.84
    static let idleOpacity: Double = 1.0
    static let scrollingOpacity: Double = 0.56
}

/// Minimal vertical dual-control floating capsule hosting the Donut AI orb above the voice trigger button.
struct iOSFloatingActionDock: View {
    let orbState: DonutOrbState
    let isStreaming: Bool
    let isExpanded: Bool
    let isScrolling: Bool
    let appearance: DonutAppearanceMode
    var triggerAppearance: DonutTriggerAppearanceConfig = .default
    let onToggleDonut: () -> Void
    let onOpenVoice: () -> Void

    private var palette: DonutThemePalette { DonutThemePalette.palette(for: appearance) }

    var body: some View {
        VStack(spacing: iOSFloatingActionDockLayout.itemSpacing) {
            DonutFloatingTrigger(
                orbState: orbState,
                isStreaming: isStreaming,
                isExpanded: isExpanded,
                appearance: appearance,
                size: iOSFloatingActionDockLayout.donutButtonSize,
                animate: true,
                accessibilityTitle: "甜圈 AI 助手",
                appearanceConfig: triggerAppearance,
                compactOnly: true,
                action: {
                    FocalHaptics.play(.softImpact)
                    onToggleDonut()
                }
            )

            Button {
                FocalHaptics.play(.softImpact)
                onOpenVoice()
            } label: {
                Image(systemName: "mic.fill")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(
                        width: iOSFloatingActionDockLayout.voiceButtonSize,
                        height: iOSFloatingActionDockLayout.voiceButtonSize
                    )
                    .background(
                        Circle()
                            .fill(FocalColorPalette.accent.color)
                    )
                    .shadow(color: .black.opacity(appearance == .dark ? 0.34 : 0.18), radius: 7, y: 3)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("打开端云混合语音入箱")
        }
        .padding(iOSFloatingActionDockLayout.containerPadding)
        .background(
            Capsule()
                .fill(.ultraThinMaterial)
                .overlay(
                    Capsule()
                        .fill(palette.outerCardFill.color.opacity(appearance == .dark ? 0.42 : 0.58))
                )
        )
        .overlay(
            Capsule()
                .strokeBorder(palette.border.color.opacity(0.85), lineWidth: 0.75)
        )
        .shadow(
            color: .black.opacity(appearance == .dark ? 0.32 : 0.12),
            radius: 10,
            y: 4
        )
        .scaleEffect(
            isScrolling ? iOSFloatingActionDockLayout.scrollingScale : iOSFloatingActionDockLayout.idleScale,
            anchor: .bottomTrailing
        )
        .opacity(
            isScrolling ? iOSFloatingActionDockLayout.scrollingOpacity : iOSFloatingActionDockLayout.idleOpacity
        )
        .animation(.easeOut(duration: 0.22), value: isScrolling)
    }
}
#endif
