import SwiftUI

/// Craft elevated surface container using continuous curvature and a dark-mode 0.5pt top inner hairline.
public struct SurfaceCard<Content: View>: View {
    @Environment(\.colorScheme) private var colorScheme

    public let tier: FocalSurfaceTier
    public let cornerRadius: CGFloat
    public let padding: CGFloat
    public let showsTopHairline: Bool
    private let content: Content

    public init(
        tier: FocalSurfaceTier = .tier1,
        cornerRadius: CGFloat = FocalSurfaceTokens.cardCornerRadius,
        padding: CGFloat = 12,
        showsTopHairline: Bool = true,
        @ViewBuilder content: () -> Content
    ) {
        self.tier = tier
        self.cornerRadius = cornerRadius
        self.padding = padding
        self.showsTopHairline = showsTopHairline
        self.content = content()
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        content
            .padding(padding)
            .background(
                shape.fill(FocalColorPalette.surface(for: tier, scheme: colorScheme))
            )
            .overlay {
                if colorScheme == .dark && showsTopHairline {
                    shape
                        .strokeBorder(
                            LinearGradient(
                                stops: [
                                    .init(color: FocalColorPalette.topHairlineColor(for: .dark), location: 0.0),
                                    .init(color: FocalColorPalette.topHairlineColor(for: .dark).opacity(0.25), location: 0.25),
                                    .init(color: .clear, location: 0.55),
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: FocalSurfaceTokens.darkTopHairlineWidth
                        )
                        .allowsHitTesting(false)
                } else {
                    shape
                        .strokeBorder(
                            FocalColorPalette.subtleBorderColor(for: colorScheme),
                            lineWidth: FocalSurfaceTokens.darkTopHairlineWidth
                        )
                        .allowsHitTesting(false)
                }
            }
            .clipShape(shape)
    }
}
