#if os(macOS)
import AppKit
import Combine
import DonutKit
import FocalCore
import Foundation
import SwiftUI

/// Independent empty Donut chat window session detached from the host task/clip context by default.
@MainActor
final class FocalDonutWindowSession: Identifiable {
    static let cascadeOffset = CGPoint(x: 28, y: -28)

    let id: UUID
    let controller: FocalDonutAssistantController
    let panelController: MacDonutPanelController

    var onOpenNewWindow: (() -> Void)?
    var onClose: ((UUID) -> Void)?

    private(set) var isClosed = false

    private let store: FocalDonutStore
    private let sizeStore: MacDonutPanelSizeStore
    private let ephemeralSuiteName: String
    private let ownsDefaultsSuite: Bool
    private var cancellables: Set<AnyCancellable> = []

    init(
        id: UUID = UUID(),
        coordinator: AppCoordinator,
        store: FocalDonutStore = .shared,
        baseSizeStore: MacDonutPanelSizeStore = .shared,
        anchorPanel: NSWindow? = nil,
        initialAppearance: DonutAppearanceMode? = nil,
        onOpenSettings: (() -> Void)? = nil,
        onOpenNewWindow: (() -> Void)? = nil,
        onClose: ((UUID) -> Void)? = nil
    ) {
        self.id = id
        self.store = store
        self.onOpenNewWindow = onOpenNewWindow
        self.onClose = onClose
        self.ephemeralSuiteName = "focal.donut.extraSession.\(id.uuidString)"
        let suiteDefaults = UserDefaults(suiteName: ephemeralSuiteName)
        self.ownsDefaultsSuite = (suiteDefaults != nil)

        let targetScreen = anchorPanel?.screen ?? NSScreen.main ?? NSScreen.screens.first
        let visibleFrame = targetScreen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let targetSize = DonutPanelSizeBounds.clampSize(baseSizeStore.defaultSize)

        let sessionSizeStore = MacDonutPanelSizeStore(defaults: suiteDefaults ?? .standard)
        sessionSizeStore.setDefaultSize(targetSize)
        sessionSizeStore.currentSize = targetSize
        if let anchorFrame = anchorPanel?.frame {
            sessionSizeStore.updateOrigin(
                Self.cascadedOrigin(from: anchorFrame, size: targetSize, visibleFrame: visibleFrame)
            )
        } else {
            let visibleRect = DonutPanelRect(
                x: Double(visibleFrame.origin.x),
                y: Double(visibleFrame.origin.y),
                width: Double(visibleFrame.width),
                height: Double(visibleFrame.height)
            )
            sessionSizeStore.updateOrigin(
                DonutPanelSizeBounds.defaultOrigin(size: targetSize, visibleFrame: visibleRect)
            )
        }
        self.sizeStore = sessionSizeStore
        self.controller = FocalDonutAssistantController(
            coordinator: coordinator,
            store: store,
            documentKey: "extra.\(id.uuidString)",
            startsWithDetachedContext: true
        )
        self.panelController = MacDonutPanelController(sizeStore: sessionSizeStore)
        self.panelController.syncAppearance(initialAppearance ?? store.embeddedConfig.appearance)

        self.panelController.onVisibilityChange = { [weak self] visible in
            guard let self, !visible else { return }
            self.close()
        }

        self.controller.$isDrawerPresented
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] isPresented in
                guard let self, !isPresented else { return }
                self.close()
            }
            .store(in: &cancellables)

        self.store.$embeddedConfig
            .map(\.appearance)
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] mode in
                guard let self else { return }
                let resolved = FocalDonutDefaults.resolveAppearance(
                    themePresetRaw: UserDefaults.standard.string(forKey: FocalDonutDefaults.themePresetUserDefaultsKey)
                        ?? FocalDonutDefaults.defaultThemePresetRaw,
                    isDark: NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua,
                    configured: mode
                )
                self.syncAppearance(resolved)
            }
            .store(in: &cancellables)

        self.onOpenSettings = onOpenSettings
    }

    private var onOpenSettings: (() -> Void)?

    /// Computes a cascaded origin offset from the anchor frame, clamped strictly within `visibleFrame`.
    static func cascadedOrigin(
        from anchorFrame: NSRect,
        size: DonutPanelSize,
        visibleFrame: NSRect,
        offset: CGPoint = cascadeOffset
    ) -> DonutPanelPoint {
        let raw = DonutPanelPoint(
            x: Double(anchorFrame.origin.x + offset.x),
            y: Double(anchorFrame.origin.y + offset.y)
        )
        let visibleRect = DonutPanelRect(
            x: Double(visibleFrame.origin.x),
            y: Double(visibleFrame.origin.y),
            width: Double(visibleFrame.width),
            height: Double(visibleFrame.height)
        )
        return DonutPanelSizeBounds.clampedOrigin(for: raw, size: size, visibleFrame: visibleRect)
    }

    func present() {
        guard !isClosed else { return }
        controller.isDrawerPresented = true
        let rootView = MacDonutPanelContentView(
            controller: controller,
            store: store,
            openSettings: { [weak self] in self?.onOpenSettings?() },
            onOpenNewWindow: { [weak self] in self?.onOpenNewWindow?() }
        )
        panelController.show(rootView: rootView)
    }

    func syncAppearance(_ mode: DonutAppearanceMode) {
        guard !isClosed else { return }
        panelController.syncAppearance(mode)
    }

    func syncInstructions() {
        guard !isClosed else { return }
        controller.objectWillChange.send()
    }

    func close() {
        guard !isClosed else { return }
        isClosed = true
        cancellables.removeAll()
        controller.cancelStreaming()
        controller.isDrawerPresented = false
        panelController.onVisibilityChange = nil
        panelController.hide()
        cleanupDefaultsSuite()
        let closeHandler = onClose
        onClose = nil
        onOpenNewWindow = nil
        onOpenSettings = nil
        closeHandler?(id)
    }

    private func cleanupDefaultsSuite() {
        guard ownsDefaultsSuite else { return }
        UserDefaults.standard.removePersistentDomain(forName: ephemeralSuiteName)
    }

    deinit {
        if ownsDefaultsSuite {
            UserDefaults.standard.removePersistentDomain(forName: ephemeralSuiteName)
        }
    }
}

/// Coordinates lifecycle, cascade anchoring, and cross-window sync for extra Donut chat windows.
@MainActor
final class FocalDonutWindowSessionRegistry: ObservableObject {
    private var orderedIDs: [UUID] = []
    private var sessions: [UUID: FocalDonutWindowSession] = [:]
    private var currentAppearance: DonutAppearanceMode?

    func openNewWindow(
        coordinator: AppCoordinator,
        store: FocalDonutStore,
        anchorPanel: NSWindow?,
        appearance: DonutAppearanceMode,
        onOpenSettings: @escaping () -> Void
    ) {
        currentAppearance = appearance
        let lastAnchor = orderedIDs.last.flatMap { sessions[$0]?.panelController.currentPanelWindow } ?? anchorPanel
        let session = FocalDonutWindowSession(
            coordinator: coordinator,
            store: store,
            baseSizeStore: .shared,
            anchorPanel: lastAnchor,
            initialAppearance: appearance,
            onOpenSettings: onOpenSettings
        )
        session.onOpenNewWindow = { [weak self, weak coordinator, weak store] in
            guard let self, let coordinator, let store else { return }
            self.openNewWindow(
                coordinator: coordinator,
                store: store,
                anchorPanel: anchorPanel,
                appearance: self.currentAppearance ?? appearance,
                onOpenSettings: onOpenSettings
            )
        }
        session.onClose = { [weak self] closedID in
            self?.sessions.removeValue(forKey: closedID)
            self?.orderedIDs.removeAll { $0 == closedID }
        }
        orderedIDs.append(session.id)
        sessions[session.id] = session
        session.present()
    }

    func syncAppearance(_ mode: DonutAppearanceMode) {
        currentAppearance = mode
        sessions.values.forEach { $0.syncAppearance(mode) }
    }

    func syncInstructions() {
        sessions.values.forEach { $0.syncInstructions() }
    }
}
#endif
