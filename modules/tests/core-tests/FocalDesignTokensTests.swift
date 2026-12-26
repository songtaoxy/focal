import Testing
@testable import FocalCore
@testable import FocalDesign

@Suite("Focal Design System Tokens & Controls")
struct FocalDesignTokensTests {
    @Test("Craft surface tiers follow monotonic luminance in light and dark modes")
    func surfaceTierLuminanceOrder() {
        let lightT0 = FocalColorPalette.surfaceToken(for: .tier0).token(for: .light).luminance
        let lightT1 = FocalColorPalette.surfaceToken(for: .tier1).token(for: .light).luminance
        let lightT2 = FocalColorPalette.surfaceToken(for: .tier2).token(for: .light).luminance
        #expect(lightT0 < lightT1)
        #expect(lightT1 < lightT2)

        let darkT0 = FocalColorPalette.surfaceToken(for: .tier0).token(for: .dark).luminance
        let darkT1 = FocalColorPalette.surfaceToken(for: .tier1).token(for: .dark).luminance
        let darkT2 = FocalColorPalette.surfaceToken(for: .tier2).token(for: .dark).luminance
        #expect(darkT0 < darkT1)
        #expect(darkT1 < darkT2)

        #expect(FocalSurfaceTokens.darkTopHairlineWidth == 0.5)
        #expect(FocalColorPalette.topHairline.token(for: .dark).alpha > 0)
        #expect(FocalColorPalette.topHairline.token(for: .dark).alpha <= 0.3)
    }

    @Test("All five TaskStatus cases map to distinct colors, glyphs, labels, and transitions")
    func fiveStateSemanticMapping() {
        let tokens = TaskStatus.allCases.map { FocalColorPalette.statusToken(for: $0) }
        #expect(Set(tokens).count == TaskStatus.allCases.count)

        let symbols = TaskStatus.allCases.map { TaskStatusGlyphSpec.symbolName(for: $0) }
        #expect(Set(symbols).count == TaskStatus.allCases.count)

        for status in TaskStatus.allCases {
            #expect(!TaskStatusGlyphSpec.symbolName(for: status).isEmpty)
            #expect(!TaskStatusGlyphSpec.accessibilityLabel(for: status).isEmpty)
            #expect(TaskStatusGlyphSpec.nextStatus(after: status) != status)
        }
        #expect(TaskStatusGlyphSpec.nextStatus(after: .todo) == .doing)
        #expect(TaskStatusGlyphSpec.nextStatus(after: .doing) == .done)
        #expect(TaskStatusGlyphSpec.nextStatus(after: .done) == .todo)
    }

    @Test("All priorities and privacy fence tags resolve to expected semantic tokens")
    func priorityAndPrivacyFenceTokens() {
        let priorityTokens = Priority.allCases.map { FocalColorPalette.priorityToken(for: $0) }
        #expect(Set(priorityTokens).count == Priority.allCases.count)

        #expect(FocalColorPalette.privacyFenceToken(for: "#private") == FocalColorPalette.privateFence)
        #expect(FocalColorPalette.privacyFenceToken(for: "  #PRIVATE ") == FocalColorPalette.privateFence)
        #expect(FocalColorPalette.privacyFenceToken(for: "@local") == FocalColorPalette.localFence)
        #expect(FocalColorPalette.privacyFenceToken(for: "@Local") == FocalColorPalette.localFence)
        #expect(FocalColorPalette.privacyFenceToken(for: "@work") == nil)
        #expect(FocalColorPalette.tagToken(for: "@work") == FocalColorPalette.neutralTag)
    }

    @Test("FocalSprings defines ordered interruptible spring specs with valid damping")
    func springSpecCompleteness() {
        #expect(FocalSprings.allSpecs.count == 3)
        for spec in FocalSprings.allSpecs {
            #expect(!spec.name.isEmpty)
            #expect(spec.response > 0)
            #expect(spec.dampingFraction > 0 && spec.dampingFraction <= 1.0)
        }
        #expect(FocalSprings.snappySpec.response < FocalSprings.fluidSpec.response)
        #expect(FocalSprings.fluidSpec.response < FocalSprings.gentleSpec.response)
    }

    @Test("Typography numeric hierarchy declares monospaced digits and formats durations")
    func typographyAndDurationFormatter() {
        for metric in FocalTypography.numericMetrics {
            #expect(metric.isMonospacedDigits)
            #expect(metric.pointSize > 0)
        }
        #expect(FocalTypography.numericLargeMetric.pointSize > FocalTypography.numericBodyMetric.pointSize)
        #expect(FocalTypography.numericBodyMetric.pointSize > FocalTypography.numericCaptionMetric.pointSize)
        #expect(FocalTypography.numericCaptionMetric.pointSize > FocalTypography.numericMicroMetric.pointSize)

        #expect(FocalDurationFormatter.format(minutes: 0) == "0m")
        #expect(FocalDurationFormatter.format(minutes: 45) == "45m")
        #expect(FocalDurationFormatter.format(minutes: 60) == "1h")
        #expect(FocalDurationFormatter.format(minutes: 95) == "1h 35m")
        #expect(FocalDurationFormatter.format(minutes: -10) == "0m")
    }

    @Test("LeafRollupBar progress ratio clamps safely across boundary inputs")
    func leafRollupProgressRatio() {
        #expect(LeafRollupBar.progressRatio(actual: 0, estimated: 0) == 0)
        #expect(LeafRollupBar.progressRatio(actual: 30, estimated: 0) == 0)
        #expect(LeafRollupBar.progressRatio(actual: 30, estimated: 60) == 0.5)
        #expect(LeafRollupBar.progressRatio(actual: 90, estimated: 60) == 1.0)
        #expect(LeafRollupBar.progressRatio(actual: -10, estimated: 60) == 0)
    }

    @Test("FocalHaptics defines valid bounded envelopes and macOS safe no-op execution")
    @MainActor
    func hapticEnvelopesAndNoOpPlayback() {
        for event in FocalHapticEvent.allCases {
            let env = FocalHaptics.envelope(for: event)
            #expect(env.intensity >= 0 && env.intensity <= 1.0)
            #expect(env.sharpness >= 0 && env.sharpness <= 1.0)
            #expect(env.duration >= 0)
            FocalHaptics.play(event)
        }
        for status in TaskStatus.allCases {
            let env = FocalHaptics.envelope(forStatus: status)
            #expect(env.intensity > 0)
            FocalHaptics.playStatusChange(to: status)
        }
        FocalHaptics.prepare()
        FocalHaptics.playSelectionTick()
    }

    @Test("FocalThemePreset defaults to .default and Bingwu palette resolves exact hex tokens and luminance order")
    func bingwuThemePresetAndColorRamp() {
        #expect(FocalThemePreset.defaultPreset == .default)
        #expect(FocalThemePreset.allCases == [.default, .bingwu])
        #expect(FocalThemePreset.default.displayName == "默认")
        #expect(FocalThemePreset.bingwu.displayName == "冰雾")

        // Default preset preserves existing static API values
        for tier in FocalSurfaceTier.allCases {
            #expect(FocalColorPalette.surfaceToken(for: tier, preset: .default) == FocalColorPalette.surfaceToken(for: tier))
        }
        #expect(FocalColorPalette.subtleBorderToken(for: .default) == FocalColorPalette.subtleBorder)
        #expect(FocalColorPalette.primaryTextToken(for: .default) == FocalColorPalette.primaryText)
        #expect(FocalColorPalette.secondaryTextToken(for: .default) == FocalColorPalette.secondaryText)
        #expect(FocalColorPalette.tertiaryTextToken(for: .default) == FocalColorPalette.tertiaryText)
        #expect(FocalColorPalette.accentToken(for: .default) == FocalColorPalette.accent)
        #expect(FocalColorPalette.statusToken(for: .doing, preset: .default) == FocalColorPalette.statusDoing)

        // Bingwu exact light-mode hex values
        let t0Light = FocalColorPalette.surfaceToken(for: .tier0, preset: .bingwu).token(for: .light)
        let t1Light = FocalColorPalette.surfaceToken(for: .tier1, preset: .bingwu).token(for: .light)
        let t2Light = FocalColorPalette.surfaceToken(for: .tier2, preset: .bingwu).token(for: .light)
        #expect(t0Light == FocalRGBAToken(hex: 0xEBF1FA))
        #expect(t1Light == FocalRGBAToken(hex: 0xF7FAFE))
        #expect(t2Light == FocalRGBAToken(hex: 0xFFFFFF))
        #expect(t0Light.luminance < t1Light.luminance)
        #expect(t1Light.luminance < t2Light.luminance)

        // Bingwu dark-mode monotonic luminance
        let t0Dark = FocalColorPalette.surfaceToken(for: .tier0, preset: .bingwu).token(for: .dark)
        let t1Dark = FocalColorPalette.surfaceToken(for: .tier1, preset: .bingwu).token(for: .dark)
        let t2Dark = FocalColorPalette.surfaceToken(for: .tier2, preset: .bingwu).token(for: .dark)
        #expect(t0Dark.luminance < t1Dark.luminance)
        #expect(t1Dark.luminance < t2Dark.luminance)

        #expect(FocalColorPalette.subtleBorderToken(for: .bingwu).token(for: .light) == FocalRGBAToken(hex: 0xC4D4E8))
        #expect(FocalColorPalette.primaryTextToken(for: .bingwu).token(for: .light) == FocalRGBAToken(hex: 0x14243C))
        #expect(FocalColorPalette.secondaryTextToken(for: .bingwu).token(for: .light) == FocalRGBAToken(hex: 0x5E7088))
        #expect(FocalColorPalette.tertiaryTextToken(for: .bingwu).token(for: .light) == FocalRGBAToken(hex: 0x8597AF))
        #expect(FocalColorPalette.accentToken(for: .bingwu).token(for: .light) == FocalRGBAToken(hex: 0x2E7CF6))
        #expect(FocalColorPalette.statusToken(for: .doing, preset: .bingwu).token(for: .light) == FocalRGBAToken(hex: 0x2E7CF6))

        let bingwuStatusTokens = TaskStatus.allCases.map { FocalColorPalette.statusToken(for: $0, preset: .bingwu) }
        #expect(Set(bingwuStatusTokens).count == TaskStatus.allCases.count)
    }
}
