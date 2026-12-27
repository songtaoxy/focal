#if os(macOS)
import SwiftUI
import DonutKit

/// Standalone floating Donut launcher pinned to the bottom-right corner of the macOS workspace canvas.
struct DonutFloatingLauncherButton: View {
    let orbState: DonutOrbState
    let isStreaming: Bool
    let isExpanded: Bool
    let appearance: DonutAppearanceMode
    let isDisabled: Bool
    var triggerAppearance: DonutTriggerAppearanceConfig = .default
    var isWindowMiniaturized: Bool = false
    let action: () -> Void

    /// Avoid idle/minimized `repeatForever` CAAnimations that trigger continuous Dock minimized-tile re-snapshots.
    private var shouldAnimate: Bool {
        !isWindowMiniaturized && (isStreaming || orbState == .capturing || orbState == .reasoning || orbState == .streaming)
    }

    var body: some View {
        DonutFloatingTrigger(
            orbState: orbState,
            isStreaming: isStreaming,
            isExpanded: isExpanded,
            appearance: appearance,
            size: DonutFloatingTriggerLayout.defaultSize,
            animate: shouldAnimate,
            accessibilityTitle: "甜圈 AI 助手",
            appearanceConfig: triggerAppearance,
            action: action
        )
        .id(shouldAnimate)
        .keyboardShortcut("j", modifiers: .command)
        .disabled(isDisabled)
        .help(isExpanded ? "收起甜圈 AI 助手 (⌘J)" : "展开甜圈 AI 助手 (⌘J)")
    }
}

/// Content hosted inside the independent movable/resizable Donut floating `NSPanel`.
struct MacDonutPanelContentView: View {
    @ObservedObject var controller: FocalDonutAssistantController
    @ObservedObject var store: FocalDonutStore
    let openSettings: () -> Void
    let onOpenNewWindow: () -> Void
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(FocalDonutDefaults.themePresetUserDefaultsKey) private var themePresetRaw: String = FocalDonutDefaults.defaultThemePresetRaw

    private var effectiveAppearance: DonutAppearanceMode {
        FocalDonutDefaults.resolveAppearance(themePresetRaw: themePresetRaw, isDark: colorScheme == .dark, configured: store.embeddedConfig.appearance)
    }

    private var drawerCardPresentationBinding: Binding<Bool> {
        Binding(
            get: { true },
            set: { newValue in
                if !newValue { controller.setDrawerPresented(false) }
            }
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            // Unmount hidden DonutDrawer so its internal DonutTorusMark(animate: true) never spins off-screen.
            if controller.isDrawerPresented {
                DonutDrawer(
                    isPresented: drawerCardPresentationBinding,
                    promptText: $controller.promptText,
                    providers: store.providers,
                    selectedModelRef: $controller.selectedModelRef,
                    thinkingEffort: $controller.selectedThinkingEffort,
                    messages: controller.messages,
                    contextBadge: controller.contextBadge,
                    hostID: .focal,
                    orbState: controller.orbState,
                    privacy: controller.privacy,
                    appearance: effectiveAppearance,
                    presentationMode: .compactSheet,
                    renderMarkdownByDefault: true,
                    skills: store.skills,
                    originalSelection: controller.capturedSelection,
                    isStreaming: controller.isStreaming,
                    isRefreshingModels: store.isRefreshingModels,
                    canRestoreContext: controller.isContextDetached,
                    onSend: { prompt, modelRef, skill in
                        controller.sendPrompt(prompt, modelRef: modelRef, skill: skill, fromOrb: false)
                    },
                    onCancel: { controller.cancelStreaming() },
                    onClearConversation: { controller.clearConversation() },
                    onClearContext: { controller.detachContext() },
                    onRestoreContext: { controller.restoreContext(trigger: .drawer) },
                    onOpenNewWindow: onOpenNewWindow,
                    onApplyProposal: { controller.applyProposal($0) },
                    onDiscardProposal: { controller.discardProposal(for: $0) },
                    onConvertToTask: { controller.convertMessageToTask($0) },
                    onRefreshModels: { Task { await store.refreshAllModels() } },
                    onOpenSettings: openSettings,
                    onSelectModel: { controller.selectModel($0, effort: $1) }
                )
                if let notice = controller.errorMessage ?? controller.statusMessage {
                    Text(notice)
                        .font(.caption)
                        .foregroundStyle(controller.errorMessage != nil ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                        .lineLimit(2)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(DonutThemePalette.palette(for: effectiveAppearance).outerCardFill.color)
                }
            } else {
                Color.clear
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea(.container, edges: .top)
    }
}

/// Mounts the floating Donut launcher (`⌘J`), independent `NSPanel` host, and command orb (`⌥Space`).
private struct MacDonutAssistantModifier: ViewModifier {
    @ObservedObject var coordinator: AppCoordinator
    @ObservedObject var store: FocalDonutStore
    @Binding var isPresented: Bool
    @StateObject private var controller: FocalDonutAssistantController
    @StateObject private var panelController = MacDonutPanelController()
    @StateObject private var sessionRegistry = FocalDonutWindowSessionRegistry()
    @State private var isWindowMiniaturized = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.openSettings) private var openSettings
    @AppStorage(FocalDonutDefaults.themePresetUserDefaultsKey) private var themePresetRaw: String = FocalDonutDefaults.defaultThemePresetRaw

    init(coordinator: AppCoordinator, store: FocalDonutStore, isPresented: Binding<Bool>) {
        self.coordinator = coordinator
        self.store = store
        self._isPresented = isPresented
        _controller = StateObject(wrappedValue: FocalDonutAssistantController(coordinator: coordinator, store: store))
    }

    private var effectiveAppearance: DonutAppearanceMode {
        FocalDonutDefaults.resolveAppearance(themePresetRaw: themePresetRaw, isDark: colorScheme == .dark, configured: store.embeddedConfig.appearance)
    }

    func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(MacWindowMiniaturizeObserver(isMiniaturized: $isWindowMiniaturized))
            .overlay(alignment: .bottomTrailing) {
                DonutFloatingLauncherButton(
                    orbState: controller.orbState,
                    isStreaming: controller.isStreaming,
                    isExpanded: controller.isDrawerPresented,
                    appearance: effectiveAppearance,
                    isDisabled: coordinator.activeSpace == nil,
                    triggerAppearance: store.embeddedConfig.triggerAppearance,
                    isWindowMiniaturized: isWindowMiniaturized,
                    action: { controller.toggleDrawer() }
                )
                .padding(.trailing, 20)
                .padding(.bottom, 20)
            }
            .toolbar {
                ToolbarItemGroup(placement: .automatic) {
                    Button { controller.openOrb() } label: {
                        Label("指令环", systemImage: "circle.dashed")
                    }
                    .keyboardShortcut(.space, modifiers: .option)
                    .disabled(coordinator.activeSpace == nil)
                    .help("唤起甜圈指令环快速拆解入箱 (⌥Space)")
                }
            }
            .overlay(alignment: .top) {
                if controller.isOrbPresented && !isWindowMiniaturized {
                    orbOverlay
                }
            }
            .onAppear {
                panelController.onVisibilityChange = { visible in
                    if controller.isDrawerPresented != visible {
                        controller.setDrawerPresented(visible)
                    }
                }
                if controller.isDrawerPresented {
                    showFloatingPanel()
                }
            }
            .onChange(of: controller.isDrawerPresented) { _, presented in
                if isPresented != presented { isPresented = presented }
                if presented {
                    showFloatingPanel()
                } else {
                    panelController.hide()
                }
            }
            .onChange(of: isPresented) { _, presented in
                if controller.isDrawerPresented != presented { controller.setDrawerPresented(presented) }
            }
            .onChange(of: effectiveAppearance) { _, mode in
                panelController.syncAppearance(mode)
                sessionRegistry.syncAppearance(mode)
            }
            .onChange(of: store.instructions) { _, _ in
                sessionRegistry.syncInstructions()
            }
            .onDisappear {
                panelController.hide()
            }
    }

    private func showFloatingPanel() {
        panelController.syncAppearance(effectiveAppearance)
        let rootView = MacDonutPanelContentView(
            controller: controller,
            store: store,
            openSettings: { openSettings() },
            onOpenNewWindow: {
                sessionRegistry.openNewWindow(
                    coordinator: coordinator,
                    store: store,
                    anchorPanel: panelController.currentPanelWindow,
                    appearance: effectiveAppearance,
                    onOpenSettings: { openSettings() }
                )
            }
        )
        panelController.show(rootView: rootView)
    }

    private var orbOverlay: some View {
        ZStack {
            Color.black.opacity(0.18)
                .ignoresSafeArea()
                .onTapGesture { controller.isOrbPresented = false }
            DonutCommandOrbView(
                promptText: $controller.orbPromptText,
                config: controller.orbConfiguration,
                appearance: effectiveAppearance,
                onSubmit: { prompt, slot, skill in
                    controller.sendPrompt(prompt, slot: slot, skill: skill, fromOrb: true)
                },
                onCancel: {
                    controller.isOrbPresented = false
                }
            )
            .padding(.top, 72)
        }
    }
}

extension View {
    func macDonutAssistantSupport(
        coordinator: AppCoordinator,
        store: FocalDonutStore = .shared,
        isPresented: Binding<Bool> = .constant(false)
    ) -> some View {
        modifier(MacDonutAssistantModifier(coordinator: coordinator, store: store, isPresented: isPresented))
    }
}
#endif
