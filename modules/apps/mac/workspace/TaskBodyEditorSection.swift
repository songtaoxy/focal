#if os(macOS)
import FocalCore
import FocalDesign
import SwiftUI

/// Lossless Markdown body editor shown inside the inspector for Path C single-task `.md` files.
struct TaskBodyEditorSection: View {
    @ObservedObject var coordinator: AppCoordinator
    let anchorID: AnchorID
    @Environment(\.colorScheme) private var colorScheme

    @State private var bodyDraft: String = ""
    @State private var originalBody: String = ""
    @State private var isPathCTask: Bool = false

    var body: some View {
        Group {
            if isPathCTask {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Markdown 正文")
                            .font(FocalTypography.caption)
                            .foregroundStyle(FocalColorPalette.secondaryText.color)
                        Spacer()
                        if bodyDraft != originalBody {
                            Button("保存正文") {
                                Task {
                                    if await coordinator.savePathCTaskBody(anchorID: anchorID, bodyMarkdown: bodyDraft) {
                                        originalBody = bodyDraft
                                    }
                                }
                            }
                            .font(FocalTypography.caption)
                            .buttonStyle(.borderless)
                        }
                    }
                    TextEditor(text: $bodyDraft)
                        .font(.system(.body, design: .monospaced))
                        .frame(minHeight: 140)
                        .padding(6)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(FocalColorPalette.surface(for: .tier0, scheme: colorScheme))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .stroke(FocalColorPalette.subtleBorderColor(for: colorScheme), lineWidth: 1)
                        )
                }
            }
        }
        .onAppear { reload() }
        .onChange(of: anchorID) { _, _ in reload() }
    }

    private func reload() {
        if let loaded = coordinator.loadPathCTaskBody(anchorID: anchorID) {
            isPathCTask = true
            originalBody = loaded
            bodyDraft = loaded
        } else {
            isPathCTask = false
            originalBody = ""
            bodyDraft = ""
        }
    }
}
#endif
