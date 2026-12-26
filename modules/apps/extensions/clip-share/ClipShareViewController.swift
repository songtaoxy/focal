#if os(iOS)
import FocalCore
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// System Share Sheet extension entrypoint (`Focal 摘录 MD`):
/// Select text or webpage in ANY iPhone app -> tap Share -> tap "Focal 摘录 MD" -> saves `.md` directly to iCloud!
@objc(ClipShareViewController)
public final class ClipShareViewController: UIViewController {
    override public func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear

        let inputItems = (extensionContext?.inputItems as? [NSExtensionItem]) ?? []
        let extractedTask = Self.makeExtractionTask(from: inputItems)

        let host = UIHostingController(
            rootView: ClipShareComposerView(
                loadPayload: {
                    let payload = await extractedTask.value
                    return (
                        markdown: payload.markdown,
                        plain: payload.plain,
                        url: payload.url,
                        title: payload.title
                    )
                },
                onComplete: { [weak self] in
                    self?.extensionContext?.completeRequest(returningItems: nil)
                },
                onCancel: { [weak self] in
                    let err = NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError)
                    self?.extensionContext?.cancelRequest(withError: err)
                }
            )
        )
        addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        host.didMove(toParent: self)
    }

    private struct ExtractedSharePayload: Sendable {
        let markdown: String
        let plain: String
        let url: String
        let title: String
    }

    private static func makeExtractionTask(
        from items: [NSExtensionItem]
    ) -> Task<ExtractedSharePayload, Never> {
        let sharedTitle = items.compactMap { $0.attributedContentText?.string }
            .first(where: { !$0.isEmpty })
            .map { String($0.prefix(80)) } ?? ""
        let providers = items.flatMap { $0.attachments ?? [] }

        return Task {
            var htmlText = ""
            var plainText = ""
            var urlString = ""

            for provider in providers {
                if htmlText.isEmpty, provider.hasItemConformingToTypeIdentifier(UTType.html.identifier),
                   let data = await loadData(from: provider, typeIdentifier: UTType.html.identifier),
                   let decoded = String(data: data, encoding: .utf8) {
                    htmlText = decoded
                }
                if urlString.isEmpty, provider.hasItemConformingToTypeIdentifier(UTType.url.identifier),
                   let data = await loadData(from: provider, typeIdentifier: UTType.url.identifier) {
                    if let url = URL(dataRepresentation: data, relativeTo: nil) {
                        urlString = url.absoluteString
                    } else if let str = String(data: data, encoding: .utf8) {
                        urlString = str.trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                }
                if plainText.isEmpty, provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier),
                   let data = await loadData(from: provider, typeIdentifier: UTType.plainText.identifier),
                   let decoded = String(data: data, encoding: .utf8) {
                    plainText = decoded
                }
            }
            let converted = htmlText.isEmpty ? "" : ClipHTMLToMarkdown.convert(htmlText)
            let finalPlain = plainText.isEmpty ? urlString : plainText
            let finalMD = converted.isEmpty ? finalPlain : converted
            return ExtractedSharePayload(markdown: finalMD, plain: finalPlain, url: urlString, title: sharedTitle)
        }
    }

    private static func loadData(from provider: NSItemProvider, typeIdentifier: String) async -> Data? {
        await withCheckedContinuation { continuation in
            provider.loadDataRepresentation(forTypeIdentifier: typeIdentifier) { data, _ in
                continuation.resume(returning: data)
            }
        }
    }
}

private struct ClipShareComposerView: View {
    let loadPayload: () async -> ClipShareViewController.ExtractedSharePayloadSnapshot
    let onComplete: () -> Void
    let onCancel: () -> Void

    @State private var excerpt: String = ""
    @State private var thought: String = ""
    @State private var tags: String = ""
    @State private var sourceURL: String = ""
    @State private var sourceTitle: String = ""
    @State private var statusMessage: String?
    @State private var isDuplicate: Bool = false
    @State private var isSaving: Bool = false
    @State private var markAsTask: Bool = false
    @State private var fallbackReason: ClipShareFallbackReason?

    fileprivate init(
        loadPayload: @escaping () async -> (markdown: String, plain: String, url: String, title: String),
        onComplete: @escaping () -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.loadPayload = {
            let p = await loadPayload()
            return .init(markdown: p.markdown, plain: p.plain, url: p.url, title: p.title)
        }
        self.onComplete = onComplete
        self.onCancel = onCancel
    }

    var body: some View {
        NavigationStack {
            Form {
                if let fallbackReason {
                    Section {
                        Text(fallbackReason.noticeText)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                if let statusMessage {
                    Section {
                        Text(statusMessage)
                            .font(.caption)
                            .foregroundStyle(isDuplicate ? .orange : .red)
                        if isDuplicate {
                            Button("仍要另存为新文件") {
                                Task { await performSave(allowDuplicate: true) }
                            }
                        }
                    }
                }
                Section("感想 (## 感想)") {
                    TextField("补充此刻的想法（可选）…", text: $thought, axis: .vertical)
                        .lineLimit(2...4)
                }
                Section("摘录内容 (.md -> iCloud)") {
                    TextEditor(text: $excerpt)
                        .frame(minHeight: 130)
                }
                Section("标签与来源") {
                    TextField("标签（逗号分隔）", text: $tags)
                    Toggle("同时标记为待办 (task: Y)", isOn: $markAsTask)
                    if !sourceURL.isEmpty {
                        Text(sourceURL)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
            .navigationTitle("Focal 摘录 MD")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消", action: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    let buttonLabel = isSaving ? "保存中…" : (fallbackReason != nil ? "投递至 tasks/" : "存入 iCloud")
                    Button(buttonLabel) {
                        Task { await performSave(allowDuplicate: false) }
                    }
                    .fontWeight(.semibold)
                    .disabled(isSaving || excerpt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .task {
                if case .atomicFallback(let reason) = await ClipShareAtomicFallback.resolveWriteMode() {
                    fallbackReason = reason
                }
                let settings = await ClipVaultService.shared.loadSettings()
                tags = settings.defaultTags
                let payload = await loadPayload()
                excerpt = payload.markdown
                sourceURL = payload.url
                sourceTitle = payload.title
            }
        }
    }

    private func performSave(allowDuplicate: Bool) async {
        isSaving = true
        let settings = await ClipVaultService.shared.loadSettings()
        let host = URL(string: sourceURL)?.host ?? "ios-share"
        let req = ClipDraftRequest(
            markdownExcerpt: excerpt, plainTextExcerpt: excerpt, formatMode: .markdown,
            thought: thought, tags: tags, sourceUrl: sourceURL, sourceTitle: sourceTitle,
            sourceApp: host, site: host, dirMode: settings.dirMode, quoteExcerpt: settings.quoteExcerpt
        )
        if fallbackReason != nil {
            await performAtomicFallback(request: req)
            return
        }
        do {
            let outcome = try await ClipVaultService.shared.saveClip(req, allowDuplicateOverride: allowDuplicate)
            if markAsTask { ClipShareAtomicFallback.promoteSavedClipIfNeeded(at: outcome.fullPath) }
            onComplete()
        } catch let err as ClipVaultServiceError {
            if case .duplicateDetected = err {
                isSaving = false; statusMessage = err.localizedDescription; isDuplicate = true
            } else {
                fallbackReason = .saveFailed; await performAtomicFallback(request: req)
            }
        } catch {
            fallbackReason = .saveFailed; await performAtomicFallback(request: req)
        }
    }

    private func performAtomicFallback(request: ClipDraftRequest) async {
        do {
            _ = try await ClipShareAtomicFallback.dropToTasksFolder(request: request, markAsTask: markAsTask)
            onComplete()
        } catch {
            isSaving = false; statusMessage = error.localizedDescription
        }
    }
}

extension ClipShareViewController {
    fileprivate struct ExtractedSharePayloadSnapshot: Sendable {
        let markdown: String
        let plain: String
        let url: String
        let title: String
    }
}
#endif
