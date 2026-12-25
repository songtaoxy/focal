#if os(macOS)
import AppKit
import FocalCore
import FocalDesign
import SwiftUI

/// Split-view browser for the shared iCloud Clip Vault (filter, search, preview, archive, and convert to task).
struct ClipVaultView: View {
    @ObservedObject var coordinator: AppCoordinator
    @Environment(\.colorScheme) private var colorScheme
    @State private var filter: ClipArchiveFilter = .pending
    @State private var searchText: String = ""
    @State private var selectedRelativePath: String?

    private var filteredItems: [ClipVaultItem] {
        coordinator.clipVaultItems.filter { item in
            switch filter {
            case .pending: if item.isArchived { return false }
            case .archived: if !item.isArchived { return false }
            case .all: break
            }
            return item.matches(query: searchText)
        }
    }

    private var selectedItem: ClipVaultItem? {
        if let path = selectedRelativePath,
           let match = filteredItems.first(where: { $0.relativePath == path }) {
            return match
        }
        return filteredItems.first
    }

    private var archivedCount: Int {
        coordinator.clipVaultItems.reduce(0) { $0 + ($1.isArchived ? 1 : 0) }
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Divider()
            if let anchorID = coordinator.clipVaultLastConvertedAnchor {
                convertedBanner(anchorID: anchorID, title: coordinator.clipVaultLastConvertedTitle ?? "新任务")
                Divider()
            }
            HSplitView {
                ClipVaultListPane(
                    coordinator: coordinator,
                    filter: $filter,
                    searchText: $searchText,
                    selectedRelativePath: $selectedRelativePath,
                    filteredItems: filteredItems,
                    archivedCount: archivedCount,
                    selectedItem: selectedItem,
                    onChooseFolder: chooseFolder
                )
                .frame(minWidth: 250, idealWidth: 300, maxWidth: 420, maxHeight: .infinity)
                rightDetailPane
                    .frame(minWidth: 360, maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(FocalColorPalette.surface(for: .tier0, scheme: colorScheme))
        .onAppear {
            syncSelectedClipVaultItem()
            Task { await coordinator.refreshClipVault() }
        }
        .onChange(of: coordinator.clipVaultItems) { _, items in
            if let selected = selectedRelativePath,
               !items.contains(where: { $0.relativePath == selected }) {
                selectedRelativePath = filteredItems.first?.relativePath
            }
            syncSelectedClipVaultItem()
        }
        .onChange(of: selectedRelativePath) { _, _ in
            syncSelectedClipVaultItem()
        }
        .onChange(of: filteredItems) { _, _ in
            syncSelectedClipVaultItem()
        }
    }

    private func syncSelectedClipVaultItem() {
        coordinator.selectedClipVaultItem = selectedItem
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("iCloud 摘录")
                        .font(FocalTypography.sectionHeader)
                        .foregroundStyle(FocalColorPalette.primaryText.color)
                    if let loc = coordinator.clipVaultLocation {
                        Text(loc.kind.badgeTitle)
                            .font(FocalTypography.caption)
                            .foregroundStyle(loc.kind.isICloudBacked ? FocalColorPalette.accent.color : FocalColorPalette.secondaryText.color)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(FocalColorPalette.surface(for: .tier2, scheme: colorScheme)))
                    }
                }
                if let loc = coordinator.clipVaultLocation {
                    Text(loc.displayPath)
                        .font(FocalTypography.caption)
                        .foregroundStyle(FocalColorPalette.tertiaryText.color)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            Spacer()
            Button {
                NotificationCenter.default.post(name: DesktopClipCoordinator.triggerCaptureNotification, object: nil)
            } label: {
                Label("桌面剪藏", systemImage: "doc.on.clipboard")
            }
            .buttonStyle(.bordered).controlSize(.small)
            .help("从当前前台应用剪藏选中文本 (⌥⇧S)")
            Button("绑定目录…") { chooseFolder() }
                .buttonStyle(.bordered).controlSize(.small)
                .help("绑定任意 iCloud Drive 或本地摘录目录（与 FocaliOS 共用同一目录）")
            if coordinator.clipVaultLocation?.kind == .customICloudBookmark {
                Button("恢复默认") {
                    Task { await coordinator.resetClipVaultFolder() }
                }
                .buttonStyle(.bordered).controlSize(.small)
            }
            Button {
                openVaultInFinder()
            } label: {
                Label("访达", systemImage: "folder")
            }
            .buttonStyle(.bordered).controlSize(.small)
            Button {
                Task { await coordinator.refreshClipVault() }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.bordered).controlSize(.small)
            .disabled(coordinator.clipVaultLoading)
            .help("重新扫描摘录目录")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func convertedBanner(anchorID: AnchorID, title: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(FocalColorPalette.statusDone.color)
            Text("已转为待办：「\(title)」")
                .font(FocalTypography.caption)
                .foregroundStyle(FocalColorPalette.primaryText.color)
                .lineLimit(1)
            Spacer()
            Button("跳转新任务") {
                Task { await coordinator.jumpToTask(anchorID: anchorID) }
            }
            .buttonStyle(.bordered).controlSize(.mini)
            Button("关闭") {
                coordinator.dismissClipVaultConvertedBanner()
            }
            .buttonStyle(.plain)
            .font(FocalTypography.caption)
            .foregroundStyle(FocalColorPalette.tertiaryText.color)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(FocalColorPalette.surface(for: .tier1, scheme: colorScheme))
    }

    @ViewBuilder
    private var rightDetailPane: some View {
        if let item = selectedItem {
            ClipVaultDetailPane(coordinator: coordinator, item: item)
        } else {
            VStack(spacing: 8) {
                Image(systemName: "doc.text")
                    .font(.system(size: 28))
                    .foregroundStyle(FocalColorPalette.tertiaryText.color)
                Text("选择一条摘录预览并分拣")
                    .font(FocalTypography.body)
                    .foregroundStyle(FocalColorPalette.secondaryText.color)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = "绑定"
        panel.message = "请选择与 FocaliOS 共用的 iCloud Drive 摘录目录"
        if panel.runModal() == .OK, let url = panel.url {
            Task { await coordinator.bindClipVaultFolder(url) }
        }
    }

    private func openVaultInFinder() {
        guard let rootURL = coordinator.clipVaultLocation?.rootURL else { return }
        if !FileManager.default.fileExists(atPath: rootURL.path) {
            try? FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
        }
        NSWorkspace.shared.open(rootURL)
    }
}
#endif
