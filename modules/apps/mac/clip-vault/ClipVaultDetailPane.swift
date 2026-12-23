#if os(macOS)
import AppKit
import FocalCore
import FocalDesign
import SwiftUI

/// Right-hand preview and one-click Path C task conversion pane for a selected clip.
struct ClipVaultDetailPane: View {
    @ObservedObject var coordinator: AppCoordinator
    let item: ClipVaultItem
    @Environment(\.colorScheme) private var colorScheme

    @State private var targetProject: String = "inbox"
    @State private var priority: Priority? = nil
    @State private var archiveAfterConvert: Bool = true
    @State private var isConverting: Bool = false
    @State private var copiedFeedback: Bool = false

    private var projectOptions: [(path: String, label: String)] {
        var seen = Set<String>()
        var result: [(String, String)] = [("inbox", "Inbox")]
        seen.insert("inbox")
        func walk(_ nodes: [ProjectHierarchyNode], depth: Int) {
            for node in nodes {
                let norm = ProjectNode.normalizePath(node.projectPath)
                if !norm.isEmpty && seen.insert(norm).inserted {
                    let indent = String(repeating: "  ", count: depth)
                    result.append((norm, "\(indent)\(node.title)"))
                }
                if let children = node.children {
                    walk(children, depth: depth + 1)
                }
            }
        }
        walk(coordinator.cachedProjectHierarchy, depth: 0)
        return result
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    headerCard
                    if !item.excerptMarkdown.isEmpty {
                        sectionCard(title: "摘录原文", bodyText: item.excerptMarkdown, copyable: true)
                    } else if !item.rawBodyMarkdown.isEmpty {
                        sectionCard(title: "正文", bodyText: item.rawBodyMarkdown, copyable: true)
                    }
                    if !item.contextMarkdown.isEmpty {
                        sectionCard(title: "上下文", bodyText: item.contextMarkdown, copyable: false)
                    }
                    if !item.thoughtMarkdown.isEmpty {
                        sectionCard(title: "感想", bodyText: item.thoughtMarkdown, copyable: false)
                    }
                }
                .padding(16)
            }
            Divider()
            actionFooter
        }
        .background(FocalColorPalette.surface(for: .tier0, scheme: colorScheme))
        .onChange(of: item.relativePath) { _, _ in
            copiedFeedback = false
        }
    }

    private var headerCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Text(item.title)
                    .font(FocalTypography.title)
                    .foregroundStyle(FocalColorPalette.primaryText.color)
                    .textSelection(.enabled)
                Spacer()
                if item.isArchived {
                    Button {
                        Task { await coordinator.restoreClip(relativePath: item.relativePath) }
                    } label: {
                        Label("还原", systemImage: "arrow.uturn.backward")
                    }
                    .buttonStyle(.bordered).controlSize(.small)
                } else {
                    Button {
                        Task { await coordinator.archiveClip(relativePath: item.relativePath) }
                    } label: {
                        Label("归档", systemImage: "archivebox")
                    }
                    .buttonStyle(.bordered).controlSize(.small)
                }
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.fullPath)])
                } label: {
                    Image(systemName: "magnifyingglass.circle")
                }
                .buttonStyle(.bordered).controlSize(.small)
                .help("在访达中定位原文件")
                Button(role: .destructive) {
                    Task { await coordinator.trashClip(relativePath: item.relativePath) }
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.bordered).controlSize(.small)
                .help("将原 .md 移到废纸篓")
            }

            HStack(spacing: 8) {
                Text(item.sourceLabel)
                    .font(FocalTypography.caption)
                    .foregroundStyle(FocalColorPalette.secondaryText.color)
                Text("·")
                    .foregroundStyle(FocalColorPalette.tertiaryText.color)
                Text(item.createdAtIso.isEmpty ? item.modifiedAt.formatted(date: .abbreviated, time: .shortened) : item.createdAtIso)
                    .font(FocalTypography.numericMicro)
                    .foregroundStyle(FocalColorPalette.tertiaryText.color)
                if !item.isStructuredClip {
                    Text("普通 Markdown")
                        .font(FocalTypography.numericMicro)
                        .foregroundStyle(FocalColorPalette.tertiaryText.color)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(FocalColorPalette.surface(for: .tier2, scheme: colorScheme)))
                }
            }

            if !item.sourceUrl.isEmpty, let url = URL(string: item.sourceUrl) {
                Link(destination: url) {
                    Label(item.sourceUrl, systemImage: "link")
                        .font(FocalTypography.caption)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }

            if !item.tags.isEmpty {
                HStack(spacing: 6) {
                    ForEach(item.tags, id: \.self) { tag in
                        Text("#\(tag)")
                            .font(FocalTypography.caption)
                            .foregroundStyle(FocalColorPalette.accent.color)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(
                                Capsule().fill(FocalColorPalette.accent.color.opacity(colorScheme == .dark ? 0.18 : 0.10))
                            )
                    }
                }
            }

            Text(item.relativePath)
                .font(FocalTypography.numericMicro)
                .foregroundStyle(FocalColorPalette.tertiaryText.color)
                .textSelection(.enabled)
        }
    }

    private func sectionCard(title: String, bodyText: String, copyable: Bool) -> some View {
        SurfaceCard(tier: .tier1, padding: 14) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(title)
                        .font(FocalTypography.caption).fontWeight(.semibold)
                        .foregroundStyle(FocalColorPalette.secondaryText.color)
                    Spacer()
                    if copyable {
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(bodyText, forType: .string)
                            copiedFeedback = true
                        } label: {
                            Label(copiedFeedback ? "已复制" : "复制", systemImage: "doc.on.doc")
                                .font(FocalTypography.caption)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(FocalColorPalette.accent.color)
                    }
                }
                Text(bodyText)
                    .font(FocalTypography.body)
                    .foregroundStyle(FocalColorPalette.primaryText.color)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var actionFooter: some View {
        HStack(spacing: 10) {
            Picker("目标项目", selection: $targetProject) {
                ForEach(projectOptions, id: \.path) { option in
                    Text(option.label).tag(option.path)
                }
            }
            .frame(maxWidth: 190)

            Picker("优先级", selection: $priority) {
                Text("无").tag(Priority?.none)
                ForEach(Priority.allCases, id: \.self) { level in
                    Text(level.rawValue.uppercased()).tag(Priority?.some(level))
                }
            }
            .frame(width: 110)

            if !item.isArchived {
                Toggle("转完归档", isOn: $archiveAfterConvert)
                    .toggleStyle(.checkbox)
                    .font(FocalTypography.caption)
            }

            Spacer()

            Button {
                convertToTask()
            } label: {
                if isConverting {
                    ProgressView().controlSize(.small)
                } else {
                    Label(
                        archiveAfterConvert && !item.isArchived ? "一键转待办并归档" : "一键转待办",
                        systemImage: "arrow.right.doc.on.clipboard"
                    )
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(isConverting || coordinator.activeSession == nil)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(FocalColorPalette.surface(for: .tier1, scheme: colorScheme))
    }

    private func convertToTask() {
        guard !isConverting else { return }
        isConverting = true
        let shouldArchive = archiveAfterConvert && !item.isArchived
        Task {
            _ = await coordinator.convertClipToTask(
                item,
                projectPath: targetProject,
                priority: priority,
                archiveAfter: shouldArchive
            )
            isConverting = false
        }
    }
}
#endif
