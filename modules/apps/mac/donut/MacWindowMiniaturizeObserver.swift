#if os(macOS)
import AppKit
import SwiftUI

/// Tracks whether the hosting `NSWindow` is currently miniaturized so continuous animations pause off-screen.
struct MacWindowMiniaturizeObserver: NSViewRepresentable {
    @Binding var isMiniaturized: Bool

    func makeNSView(context: Context) -> ObserverNSView {
        let view = ObserverNSView()
        view.onMiniaturizeChange = { miniaturized in
            if isMiniaturized != miniaturized {
                isMiniaturized = miniaturized
            }
        }
        return view
    }

    func updateNSView(_ nsView: ObserverNSView, context: Context) {
        nsView.onMiniaturizeChange = { miniaturized in
            if isMiniaturized != miniaturized {
                isMiniaturized = miniaturized
            }
        }
        nsView.syncState()
    }

    final class ObserverNSView: NSView {
        var onMiniaturizeChange: ((Bool) -> Void)?
        private weak var observedWindow: NSWindow?
        private nonisolated(unsafe) var tokens: [NSObjectProtocol] = []

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            attach(to: window)
        }

        func syncState() {
            guard let window else { return }
            let miniaturized = window.isMiniaturized
            DispatchQueue.main.async { [weak self] in
                self?.onMiniaturizeChange?(miniaturized)
            }
        }

        private func attach(to newWindow: NSWindow?) {
            guard observedWindow !== newWindow else { return }
            detach()
            observedWindow = newWindow
            guard let newWindow else { return }
            let center = NotificationCenter.default
            tokens.append(center.addObserver(
                forName: NSWindow.willMiniaturizeNotification,
                object: newWindow,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.onMiniaturizeChange?(true) }
            })
            tokens.append(center.addObserver(
                forName: NSWindow.didMiniaturizeNotification,
                object: newWindow,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.onMiniaturizeChange?(true) }
            })
            tokens.append(center.addObserver(
                forName: NSWindow.didDeminiaturizeNotification,
                object: newWindow,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.onMiniaturizeChange?(false) }
            })
            syncState()
        }

        private func detach() {
            let center = NotificationCenter.default
            for token in tokens { center.removeObserver(token) }
            tokens.removeAll()
            observedWindow = nil
        }

        deinit {
            let center = NotificationCenter.default
            for token in tokens { center.removeObserver(token) }
        }
    }
}
#endif
