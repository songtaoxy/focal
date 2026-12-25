#if os(macOS)
import SwiftUI
import DonutKit

/// Mounts Donut drawer (`⌘J`), floating command orb (`⌥Space`), and toolbar triggers onto `MacWorkspaceView`.
private struct MacDonutAssistantModifier: ViewModifier {
    @ObservedObject var coordinator: AppCoordinator
    @ObservedObject var store: FocalDonutStore
    @StateObject private var controller: MacDonutAssistantController
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.openSettings) private var openSettings

    init(coordinator: AppCoordinator, store: FocalDonutStore) {
        self.coordinator = coordinator
        self.store = store
        _controller = StateObject(wrappedValue: MacDonutAssistantController(coordinator: coordinator, store: store))
    }

    private var effectiveAppearance: DonutAppearanceMode {
        colorScheme == .dark ? .dark : store.embeddedConfig.appearance
    }

    func body(content: Content) -> some View {
        HStack(spacing: 0) {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if controller.isDrawerPresented {
                drawerPanel
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .automatic) {
                Button { controller.toggleDrawer() } label: {
                    Label("甜圈 AI", systemImage: "sparkles")
                }
                .keyboardShortcut("j", modifiers: .command)
                .disabled(coordinator.activeSpace == nil)
                .help("开关右侧甜圈 AI 助手抽屉 (⌘J)")

                Button { controller.openOrb() } label: {
                    Label("指令环", systemImage: "circle.dashed")
                }
                .keyboardShortcut(.space, modifiers: .option)
                .disabled(coordinator.activeSpace == nil)
                .help("唤起甜圈指令环快速拆解入箱 (⌥Space)")
            }
        }
        .overlay(alignment: .top) {
            if controller.isOrbPresented {
                orbOverlay
            }
        }
    }

    private var drawerPanel: some View {
        VStack(spacing: 0) {
            DonutDrawer(
                isPresented: $controller.isDrawerPresented,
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
                skills: store.skills,
                originalSelection: controller.capturedSelection,
                isStreaming: controller.isStreaming,
                isRefreshingModels: store.isRefreshingModels,
                onSend: { prompt, modelRef, skill in
                    controller.sendPrompt(prompt, modelRef: modelRef, skill: skill, fromOrb: false)
                },
                onCancel: {
                    controller.cancelStreaming()
                },
                onClearConversation: {
                    controller.clearConversation()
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
                    openSettings()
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
                    .padding(.bottom, 8)
            }
        }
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
        store: FocalDonutStore = .shared
    ) -> some View {
        modifier(MacDonutAssistantModifier(coordinator: coordinator, store: store))
    }
}
#endif
