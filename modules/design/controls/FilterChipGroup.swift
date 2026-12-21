import SwiftUI

/// Descriptor for a single chip inside `FilterChipGroup`.
public struct FilterChipItem<ID: Hashable & Sendable>: Identifiable, Sendable, Equatable {
    public let id: ID
    public let title: String
    public let count: Int?
    public let systemImage: String?
    public let tint: Color?

    public init(
        id: ID,
        title: String,
        count: Int? = nil,
        systemImage: String? = nil,
        tint: Color? = nil
    ) {
        self.id = id
        self.title = title
        self.count = count
        self.systemImage = systemImage
        self.tint = tint
    }
}

/// Horizontal view filter pill strip with spring transitions and haptic selection ticks.
public struct FilterChipGroup<ID: Hashable & Sendable>: View {
    @Environment(\.colorScheme) private var colorScheme

    public let items: [FilterChipItem<ID>]
    @Binding public var selection: ID
    public let onSelectionChanged: ((ID) -> Void)?

    public init(
        items: [FilterChipItem<ID>],
        selection: Binding<ID>,
        onSelectionChanged: ((ID) -> Void)? = nil
    ) {
        self.items = items
        self._selection = selection
        self.onSelectionChanged = onSelectionChanged
    }

    public var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(items) { item in
                    chipButton(for: item)
                }
            }
            .padding(.horizontal, 2)
            .padding(.vertical, 2)
        }
    }

    @ViewBuilder
    private func chipButton(for item: FilterChipItem<ID>) -> some View {
        let isSelected = selection == item.id
        let chipTint = item.tint ?? FocalColorPalette.accent.color
        let shape = RoundedRectangle(cornerRadius: FocalSurfaceTokens.pillCornerRadius, style: .continuous)

        Button {
            guard selection != item.id else { return }
            FocalHaptics.playSelectionTick()
            withAnimation(FocalSprings.snappy) {
                selection = item.id
            }
            onSelectionChanged?(item.id)
        } label: {
            HStack(spacing: 5) {
                if let systemImage = item.systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 11, weight: .semibold))
                }
                Text(item.title)
                    .font(FocalTypography.pillLabel)
                    .lineLimit(1)
                if let count = item.count {
                    Text("\(count)")
                        .focalMonospacedNumeric(FocalTypography.numericMicro)
                        .opacity(isSelected ? 0.92 : 0.68)
                }
            }
            .foregroundStyle(isSelected ? chipTint : FocalColorPalette.secondaryText.color)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                shape.fill(
                    isSelected
                        ? chipTint.opacity(colorScheme == .dark ? 0.22 : 0.14)
                        : FocalColorPalette.surface(for: .tier1, scheme: colorScheme)
                )
            )
            .overlay {
                if isSelected && colorScheme == .dark {
                    shape
                        .strokeBorder(
                            LinearGradient(
                                colors: [FocalColorPalette.topHairlineColor(for: .dark), .clear],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: FocalSurfaceTokens.darkTopHairlineWidth
                        )
                        .allowsHitTesting(false)
                }
            }
            .clipShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
