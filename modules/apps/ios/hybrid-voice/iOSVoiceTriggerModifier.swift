#if os(iOS)
import FocalDesign
import SwiftUI

/// Floating thumb-zone voice trigger overlay keeping `iOSFocusListView` under the 250-line charter cap.
private struct iOSVoiceOverlayModifier: ViewModifier {
    @ObservedObject var coordinator: AppCoordinator
    @State private var isVoiceSheetPresented = false

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottomTrailing) {
                Button {
                    FocalHaptics.play(.softImpact)
                    isVoiceSheetPresented = true
                } label: {
                    Image(systemName: "mic.fill")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 54, height: 54)
                        .background(
                            Circle()
                                .fill(FocalColorPalette.accent.color)
                        )
                        .shadow(color: .black.opacity(0.22), radius: 10, y: 4)
                }
                .padding(.trailing, 20)
                .padding(.bottom, 24)
                .accessibilityLabel("打开端云混合语音入箱")
            }
            .sheet(isPresented: $isVoiceSheetPresented) {
                iOSHybridVoiceSheet(coordinator: coordinator)
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.hidden)
            }
    }
}

extension View {
    func iosHybridVoiceOverlay(coordinator: AppCoordinator) -> some View {
        modifier(iOSVoiceOverlayModifier(coordinator: coordinator))
    }
}
#endif
