import SwiftUI
import DonutKit
#if canImport(AppKit)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif

/// Native grouped settings view for session continuity, dual-layer instructions, and composed prompt preview.
struct FocalDonutInstructionsSettingsSection: View {
    @ObservedObject var store: FocalDonutStore
    @State private var showPreviewSheet = false
    @State private var didCopyPreview = false

    private var composedPreview: String {
        store.composeSystemPrompt()
    }

    var body: some View {
        Form {
            DonutSessionContinuitySection(policy: $store.instructions.sessionContinuity)

            DonutInstructionsSettingsSections(
                config: $store.instructions,
                latestBuiltInManual: store.latestBuiltInManual,
                hostDisplayName: "Focal"
            )

            Section("组合系统提示词预览（结构化 Markdown 契约）") {
                DonutMarkdownSummaryCard(
                    text: composedPreview,
                    placeholder: "暂无组合提示词内容"
                )

                HStack(spacing: 10) {
                    Button(didCopyPreview ? "已复制" : "复制提示词") {
                        copyText(composedPreview)
                        didCopyPreview = true
                        Task { @MainActor in
                            try? await Task.sleep(for: .seconds(1.5))
                            didCopyPreview = false
                        }
                    }
                    Spacer()
                    Button("查看完整预览…") {
                        showPreviewSheet = true
                    }
                }
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $showPreviewSheet) {
            DonutMarkdownPreviewSheet(
                title: "组合系统提示词预览",
                subtitle: "按输出契约、内置说明与用户自定义指令分层拼装",
                content: composedPreview
            )
        }
    }

    private func copyText(_ text: String) {
        #if canImport(AppKit)
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        #elseif canImport(UIKit)
        UIPasteboard.general.string = text
        #endif
    }
}
