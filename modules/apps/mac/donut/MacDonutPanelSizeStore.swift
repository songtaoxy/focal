#if os(macOS)
import AppKit
import Combine
import FocalCore
import Foundation

/// Persists Donut floating panel default size, custom presets, and dragged origin for macOS.
@MainActor
final class MacDonutPanelSizeStore: ObservableObject {
    static let shared = MacDonutPanelSizeStore()

    private enum Keys {
        static let defaultSize = "focal.donut.panel.defaultSize.v1"
        static let customPresets = "focal.donut.panel.customPresets.v1"
        static let savedOrigin = "focal.donut.panel.savedOrigin.v1"
    }

    private let defaults: UserDefaults
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    @Published private(set) var defaultSize: DonutPanelSize
    @Published private(set) var customPresets: [DonutPanelSizePreset]
    @Published var currentSize: DonutPanelSize
    @Published var activeScreenSize: DonutPanelSize
    private(set) var savedOrigin: DonutPanelPoint?

    /// Invoked whenever Settings asks to immediately apply a size to the floating panel.
    var onApplySize: ((DonutPanelSize, Bool) -> Void)?

    var allPresets: [DonutPanelSizePreset] {
        DonutPanelSizePreset.builtInPresets + customPresets
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let loadedDefault = Self.decode(DonutPanelSize.self, key: Keys.defaultSize, from: defaults, decoder: decoder)
            .map(DonutPanelSizeBounds.clampSize) ?? DonutPanelSizeBounds.defaultSize
        let loadedPresets = Self.decode([DonutPanelSizePreset].self, key: Keys.customPresets, from: defaults, decoder: decoder) ?? []
        let loadedOrigin = Self.decode(DonutPanelPoint.self, key: Keys.savedOrigin, from: defaults, decoder: decoder)
        let screen = NSScreen.main?.visibleFrame.size ?? NSSize(width: 1440, height: 900)

        self.defaultSize = loadedDefault
        self.customPresets = loadedPresets.filter { !$0.isBuiltIn }
        self.currentSize = loadedDefault
        self.activeScreenSize = DonutPanelSize(width: Double(screen.width), height: Double(screen.height))
        self.savedOrigin = loadedOrigin
    }

    func setDefaultSize(_ size: DonutPanelSize) {
        let clamped = DonutPanelSizeBounds.clampSize(size)
        guard defaultSize != clamped else { return }
        defaultSize = clamped
        persist(clamped, key: Keys.defaultSize)
    }

    func applySize(_ size: DonutPanelSize, animate: Bool = true) {
        let clamped = DonutPanelSizeBounds.clampSize(size)
        currentSize = clamped
        onApplySize?(clamped, animate)
    }

    func applyPreset(_ preset: DonutPanelSizePreset, animate: Bool = true) {
        let target = preset.resolvedSize(screenSize: currentScreenSize())
        applySize(target, animate: animate)
    }

    func setDefaultPreset(_ preset: DonutPanelSizePreset) {
        let target = preset.resolvedSize(screenSize: currentScreenSize())
        setDefaultSize(target)
    }

    func isDefaultPreset(_ preset: DonutPanelSizePreset) -> Bool {
        DonutPanelSizeBounds.matches(preset.resolvedSize(screenSize: currentScreenSize()), defaultSize)
    }

    @discardableResult
    func addExplicitPreset(name: String, width: Double, height: Double) -> DonutPanelSizePreset {
        let size = DonutPanelSizeBounds.clampSize(DonutPanelSize(width: width, height: height))
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = trimmed.isEmpty ? "自定义 \(Int(size.width))×\(Int(size.height))" : trimmed
        let preset = DonutPanelSizePreset(
            id: "custom.\(UUID().uuidString.lowercased())",
            name: finalName,
            width: size.width,
            height: size.height,
            isBuiltIn: false
        )
        customPresets.append(preset)
        persist(customPresets, key: Keys.customPresets)
        return preset
    }

    @discardableResult
    func addCurrentPreset(name: String) -> DonutPanelSizePreset {
        addExplicitPreset(name: name, width: currentSize.width, height: currentSize.height)
    }

    @discardableResult
    func addPercentPreset(name: String, widthPercent: Double, heightPercent: Double) -> DonutPanelSizePreset {
        let wp = DonutPanelSizeBounds.clampPercent(widthPercent)
        let hp = DonutPanelSizeBounds.clampPercent(heightPercent)
        let resolved = DonutPanelSizeBounds.resolvedSize(
            widthPercent: wp,
            heightPercent: hp,
            screenSize: currentScreenSize()
        )
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = trimmed.isEmpty ? "屏幕 \(Int(wp))%×\(Int(hp))%" : trimmed
        let preset = DonutPanelSizePreset(
            id: "custom.\(UUID().uuidString.lowercased())",
            name: finalName,
            width: resolved.width,
            height: resolved.height,
            isBuiltIn: false,
            widthPercent: wp,
            heightPercent: hp
        )
        customPresets.append(preset)
        persist(customPresets, key: Keys.customPresets)
        return preset
    }

    func removeCustomPreset(id: String) {
        let before = customPresets.count
        customPresets.removeAll { $0.id == id && !$0.isBuiltIn }
        if customPresets.count != before {
            persist(customPresets, key: Keys.customPresets)
        }
    }

    func updateOrigin(_ origin: DonutPanelPoint) {
        savedOrigin = origin
        persist(origin, key: Keys.savedOrigin)
    }

    func resetOrigin() {
        savedOrigin = nil
        defaults.removeObject(forKey: Keys.savedOrigin)
    }

    func syncMetrics(contentSize: DonutPanelSize, screenSize: DonutPanelSize?) {
        let clamped = DonutPanelSizeBounds.clampSize(contentSize)
        if !DonutPanelSizeBounds.matches(currentSize, clamped, tolerance: 0.5) {
            currentSize = clamped
        }
        if let screenSize, screenSize.width > 0, screenSize.height > 0 {
            if !DonutPanelSizeBounds.matches(activeScreenSize, screenSize, tolerance: 1.0) {
                activeScreenSize = screenSize
            }
        }
    }

    func currentScreenSize() -> DonutPanelSize {
        if let mainSize = NSScreen.main?.visibleFrame.size, mainSize.width > 0, mainSize.height > 0 {
            return DonutPanelSize(width: Double(mainSize.width), height: Double(mainSize.height))
        }
        return activeScreenSize
    }

    private func persist<T: Encodable>(_ value: T, key: String) {
        if let data = try? encoder.encode(value) {
            defaults.set(data, forKey: key)
        }
    }

    private static func decode<T: Decodable>(_ type: T.Type, key: String, from defaults: UserDefaults, decoder: JSONDecoder) -> T? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? decoder.decode(type, from: data)
    }
}
#endif
