import Foundation
import Testing
@testable import FocalCore

@Suite("Donut Floating Panel Size Models")
struct DonutPanelSizeModelsTests {
    @Test("Clamps width, height, and percentages safely including non-finite values")
    func boundsClamping() {
        #expect(DonutPanelSizeBounds.clampWidth(100) == 340)
        #expect(DonutPanelSizeBounds.clampWidth(2400) == 1600)
        #expect(DonutPanelSizeBounds.clampWidth(.nan) == 420)
        #expect(DonutPanelSizeBounds.clampWidth(.infinity) == 420)
        #expect(DonutPanelSizeBounds.clampWidth(421.6) == 422)

        #expect(DonutPanelSizeBounds.clampHeight(200) == 420)
        #expect(DonutPanelSizeBounds.clampHeight(1800) == 1200)
        #expect(DonutPanelSizeBounds.clampHeight(.nan) == 620)

        #expect(DonutPanelSizeBounds.clampPercent(5) == 20)
        #expect(DonutPanelSizeBounds.clampPercent(150) == 100)
        #expect(DonutPanelSizeBounds.clampPercent(.nan) == 20)

        #expect(DonutPanelSizeBounds.matches(
            DonutPanelSize(width: 420, height: 620),
            DonutPanelSize(width: 421.5, height: 618.5)
        ))
        #expect(!DonutPanelSizeBounds.matches(
            DonutPanelSize(width: 420, height: 620),
            DonutPanelSize(width: 423, height: 620)
        ))
    }

    @Test("Clamps initial and recentered origins inside visible screen frame")
    func originPositioning() {
        let visible = DonutPanelRect(x: 0, y: 25, width: 1440, height: 875)
        let size = DonutPanelSize(width: 420, height: 620)

        let initial = DonutPanelSizeBounds.defaultOrigin(size: size, visibleFrame: visible)
        #expect(initial.x >= visible.minX)
        #expect(initial.x + size.width <= visible.maxX)
        #expect(initial.y >= visible.minY)
        #expect(initial.y + size.height <= visible.maxY)

        let offscreen = DonutPanelPoint(x: 5000, y: -300)
        let clamped = DonutPanelSizeBounds.clampedOrigin(for: offscreen, size: size, visibleFrame: visible)
        #expect(clamped.x + size.width <= visible.maxX)
        #expect(clamped.y >= visible.minY)

        let currentFrame = DonutPanelRect(x: 900, y: 120, width: 420, height: 620)
        let largeSize = DonutPanelSize(width: 760, height: 820)
        let recentered = DonutPanelSizeBounds.recenteredOrigin(from: currentFrame, newSize: largeSize, visibleFrame: visible)
        #expect(recentered.x >= visible.minX)
        #expect(recentered.x + largeSize.width <= visible.maxX)
        #expect(recentered.y >= visible.minY)
        #expect(recentered.y + largeSize.height <= visible.maxY)
    }

    @Test("Built-in presets and percentage presets resolve dynamically and round-trip Codable")
    func presetsAndPercentageResolution() throws {
        let builtIn = DonutPanelSizePreset.builtInPresets
        #expect(builtIn.count == 4)
        #expect(builtIn.allSatisfy { $0.isBuiltIn })
        #expect(builtIn.map { $0.name } == ["紧凑", "标准", "宽幅", "大屏"])
        #expect(builtIn[0].resolvedSize(screenSize: DonutPanelSize(width: 1440, height: 900)) == DonutPanelSize(width: 360, height: 500))
        #expect(builtIn[1].resolvedSize(screenSize: DonutPanelSize(width: 1440, height: 900)) == DonutPanelSize(width: 420, height: 620))
        #expect(builtIn[2].resolvedSize(screenSize: DonutPanelSize(width: 1440, height: 900)) == DonutPanelSize(width: 560, height: 720))
        #expect(builtIn[3].resolvedSize(screenSize: DonutPanelSize(width: 1440, height: 900)) == DonutPanelSize(width: 760, height: 820))

        let percentPreset = DonutPanelSizePreset(
            id: "custom.pct",
            name: "半屏高",
            width: 420,
            height: 620,
            isBuiltIn: false,
            widthPercent: 50,
            heightPercent: 80
        )
        #expect(percentPreset.isPercentageBased)
        #expect(percentPreset.resolvedSize(screenSize: DonutPanelSize(width: 1200, height: 800)) == DonutPanelSize(width: 600, height: 640))
        #expect(percentPreset.resolvedSize(screenSize: DonutPanelSize(width: 2000, height: 1800)) == DonutPanelSize(width: 1000, height: 1200))
        #expect(percentPreset.resolvedSize(screenSize: DonutPanelSize(width: 500, height: 400)) == DonutPanelSize(width: 340, height: 420))
        #expect(percentPreset.summary(screenSize: DonutPanelSize(width: 1200, height: 800)).contains("50% × 80%"))

        let encoded = try JSONEncoder().encode(percentPreset)
        let decoded = try JSONDecoder().decode(DonutPanelSizePreset.self, from: encoded)
        #expect(decoded == percentPreset)
    }

    @Test("Toggle state machine round-trips between default and last manual custom size")
    func toggleStateMachine() {
        let defaultSize = DonutPanelSizeBounds.defaultSize
        let customA = DonutPanelSize(width: 560, height: 720)
        let customB = DonutPanelSize(width: 680, height: 780)
        var state = DonutPanelSizeToggleState()

        #expect(state.toggleTarget(currentSize: defaultSize, defaultSize: defaultSize) == nil)

        // From custom -> records custom and targets default
        #expect(state.toggleTarget(currentSize: customA, defaultSize: defaultSize) == defaultSize)
        #expect(state.lastCustomSize == customA)

        // From default -> targets last custom
        #expect(state.toggleTarget(currentSize: defaultSize, defaultSize: defaultSize) == customA)

        // Tolerance jitter still counts as default
        let jitterDefault = DonutPanelSize(width: 421, height: 619)
        #expect(state.toggleTarget(currentSize: jitterDefault, defaultSize: defaultSize) == customA)

        // Manual resize back to default must not erase previous custom size
        state.recordManualResize(to: jitterDefault, defaultSize: defaultSize)
        #expect(state.lastCustomSize == customA)

        // Manual resize to new custom updates memory
        state.recordManualResize(to: customB, defaultSize: defaultSize)
        #expect(state.lastCustomSize == customB)
        #expect(state.toggleTarget(currentSize: defaultSize, defaultSize: defaultSize) == customB)

        state.reset()
        #expect(state.lastCustomSize == nil)
    }
}
