#if os(iOS)
import DonutKit
import FocalDesign
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Sheet detent and corner geometry for the iPhone Donut peek/expand assistant drawer.
enum iOSDonutSheetLayout {
    static let halfDetent: PresentationDetent = .fraction(0.46)
    static let fullDetent: PresentationDetent = .large
    static let cornerRadius: CGFloat = 24
    static let detents: Set<PresentationDetent> = [halfDetent, fullDetent]
}

/// Mounts the bottom-right dual floating dock, adaptive half-screen peek Donut sheet, and voice sheet onto `iOSFocusListView`.
private struct iOSDonutAssistantModifier: ViewModifier {
    @ObservedObject var coordinator: AppCoordinator
    @ObservedObject var store: FocalDonutStore
    let isScrolling: Bool

    @StateObject private var controller: FocalDonutAssistantController
    @State private var isVoiceSheetPresented = false
    @State private var isSettingsPresented = false
    @State private var sheetDetent: PresentationDetent = iOSDonutSheetLayout.halfDetent
    @Environment(\.colorScheme) private var colorScheme

    init(coordinator: AppCoordinator, store: FocalDonutStore, isScrolling: Bool) {
        self.coordinator = coordinator
        self.store = store
        self.isScrolling = isScrolling
        _controller = StateObject(
            wrappedValue: FocalDonutAssistantController(coordinator: coordinator, store: store)
        )
    }

    private var effectiveAppearance: DonutAppearanceMode {
        colorScheme == .dark ? .dark : store.embeddedConfig.appearance
    }

    private var palette: DonutThemePalette {
        DonutThemePalette.palette(for: effectiveAppearance)
    }

    private var sheetPresentedBinding: Binding<Bool> {
        Binding(
            get: { controller.isDrawerPresented },
            set: { controller.setDrawerPresented($0) }
        )
    }

    private var drawerContentBinding: Binding<Bool> {
        Binding(
            get: { true },
            set: { newValue in
                if !newValue { controller.setDrawerPresented(false) }
            }
        )
    }

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottomTrailing) {
                iOSFloatingActionDock(
                    orbState: controller.orbState,
                    isStreaming: controller.isStreaming,
                    isExpanded: controller.isDrawerPresented,
                    isScrolling: isScrolling,
                    appearance: effectiveAppearance,
                    triggerAppearance: store.embeddedConfig.triggerAppearance,
                    onToggleDonut: { controller.toggleDrawer() },
                    onOpenVoice: { isVoiceSheetPresented = true }
                )
                .padding(.trailing, iOSFloatingActionDockLayout.trailingPadding)
                .padding(.bottom, iOSFloatingActionDockLayout.bottomPadding)
            }
            .sheet(isPresented: $isVoiceSheetPresented) {
                iOSHybridVoiceSheet(coordinator: coordinator)
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.hidden)
            }
            .sheet(isPresented: sheetPresentedBinding) {
                donutSheetContent
                    .presentationDetents(iOSDonutSheetLayout.detents, selection: $sheetDetent)
                    .presentationBackgroundInteraction(.enabled(upThrough: iOSDonutSheetLayout.halfDetent))
                    .presentationCornerRadius(iOSDonutSheetLayout.cornerRadius)
                    .presentationDragIndicator(.visible)
            }
            .onChange(of: controller.isDrawerPresented) { _, presented in
                if presented {
                    sheetDetent = iOSDonutSheetLayout.halfDetent
                }
            }
            .onChange(of: coordinator.highlightedTaskAnchor) { _, _ in
                refreshContextIfOpen()
            }
            .onChange(of: coordinator.selectedClipVaultItem?.relativePath) { _, _ in
                refreshContextIfOpen()
            }
            #if canImport(UIKit)
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
                guard controller.isDrawerPresented, sheetDetent != iOSDonutSheetLayout.fullDetent else { return }
                withAnimation(.easeOut(duration: 0.25)) {
                    sheetDetent = iOSDonutSheetLayout.fullDetent
                }
            }
            #endif
    }

    private func refreshContextIfOpen() {
        guard controller.isDrawerPresented else { return }
        Task { await controller.refreshContext(trigger: .drawer) }
    }

    private var donutSheetContent: some View {
        VStack(spacing: 0) {
            DonutDrawer(
                isPresented: drawerContentBinding,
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
                onCancel: {
                    controller.cancelStreaming()
                },
                onClearConversation: {
                    controller.clearConversation()
                },
                onClearContext: {
                    controller.detachContext()
                },
                onRestoreContext: {
                    controller.restoreContext(trigger: .drawer)
                },
                onApplyProposal: { proposal in
                    controller.applyProposal(proposal)
                },
                onDiscardProposal: { message in
                    controller.discardProposal(for: message)
                },
                onConvertToTask: { message in
                    controller.convertMessageToTask(message)
                },
                onRefreshModels: {
                    Task { await store.refreshAllModels() }
                },
                onOpenSettings: {
                    isSettingsPresented = true
                },
                onSelectModel: { modelRef, effort in
                    controller.selectModel(modelRef, effort: effort)
                }
            )
            if let notice = controller.errorMessage ?? controller.statusMessage {
                Text(notice)
                    .font(.caption)
                    .foregroundStyle(controller.errorMessage != nil ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                    .lineLimit(2)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(palette.outerCardFill.color)
            }
        }
        .background(palette.outerCardFill.color)
        .sheet(isPresented: $isSettingsPresented) {
            NavigationStack {
                FocalDonutSettingsView(store: store)
                    .navigationTitle("AI 模型与隐私")
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("完成") { isSettingsPresented = false }
                        }
                    }
            }
        }
    }
}

extension View {
    /// Attaches the iPhone Donut floating dual dock and adaptive half-screen peek assistant sheet.
    func iosDonutAssistantSupport(
        coordinator: AppCoordinator,
        store: FocalDonutStore = .shared,
        isScrolling: Bool = false
    ) -> some View {
        modifier(
            iOSDonutAssistantModifier(
                coordinator: coordinator,
                store: store,
                isScrolling: isScrolling
            )
        )
    }
}
#endif
