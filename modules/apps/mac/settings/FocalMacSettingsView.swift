#if os(macOS)
import AppKit
import FocalCore
import FocalDesign
import SwiftUI

private enum FocalSettingsGroup: String, CaseIterable, Identifiable {
    case system = "系统"
    case vault = "库与过滤"
    case capture = "捕获与剪藏"
    case intelligence = "AI 与模型"
    var id: String { rawValue }
}

private enum FocalSettingsCategory: String, CaseIterable, Identifiable {
    case general
    case toolbar
    case vaultDirectories
    case vaultFilter
    case desktopClip
    case sourceEditor
    case aiModels
    case donutPanel

    var id: String { rawValue }

    var group: FocalSettingsGroup {
        switch self {
        case .general, .toolbar: return .system
        case .vaultDirectories, .vaultFilter: return .vault
        case .desktopClip, .sourceEditor: return .capture
        case .aiModels, .donutPanel: return .intelligence
        }
    }

    var title: String {
        switch self {
        case .general: return "通用与启动"
        case .toolbar: return "工具栏"
        case .vaultDirectories: return "库与目录"
        case .vaultFilter: return "排除与正则"
        case .desktopClip: return "桌面剪藏"
        case .sourceEditor: return "原文与外部工具"
        case .aiModels: return "AI 模型与助手"
        case .donutPanel: return "甜圈悬浮面板"
        }
    }

    var symbolName: String {
        switch self {
        case .general: return "gearshape.fill"
        case .toolbar: return "menubar.rectangle"
        case .vaultDirectories: return "externaldrive.fill.badge.plus"
        case .vaultFilter: return "line.3.horizontal.decrease.circle.fill"
        case .desktopClip: return "doc.on.clipboard.fill"
        case .sourceEditor: return "doc.text.magnifyingglass"
        case .aiModels: return "sparkles"
        case .donutPanel: return "macwindow.on.rectangle"
        }
    }

    var tint: Color {
        switch self {
        case .general: return .blue
        case .toolbar: return Color(red: 0.35, green: 0.42, blue: 0.54)
        case .vaultDirectories: return .teal
        case .vaultFilter: return .orange
        case .desktopClip: return .indigo
        case .sourceEditor: return .mint
        case .aiModels: return .purple
        case .donutPanel: return .cyan
        }
    }

    var searchKeywords: [String] {
        switch self {
        case .general:
            return ["general", "appearance", "theme", "preset", "bingwu", "launch", "login", "startup", "boot", "外观", "主题", "预设", "冰雾", "开机", "自启", "启动", "通用", "登录项"]
        case .toolbar:
            return ["toolbar", "topbar", "order", "sort", "drag", "visibility", "hide", "show", "compact", "preset", "reset", "customize", "actions", "inspector", "settings", "工具栏", "顶栏", "排序", "拖拽", "显隐", "隐藏", "显示", "精简", "预设", "恢复默认", "自定义", "操作", "检查器", "设置"]
        case .vaultDirectories:
            return ["vault", "space", "library", "folder", "mount", "directory", "bookmark", "reauthorize", "primary", "alias", "finder", "icloud", "库", "目录", "挂载", "书签", "重授权", "主写入", "别名", "剪藏目录"]
        case .vaultFilter:
            return ["filter", "ignore", "exclude", "regex", "pattern", "hidden", "inherit", "extend", "override", "preview", "rescan", "过滤", "排除", "忽略", "正则", "隐藏", "继承", "追加", "覆盖", "试算", "重扫"]
        case .desktopClip:
            return ["clip", "desktop", "markdown", "hotkey", "selection", "popover", "accessibility", "folder", "tags", "inbox", "剪藏", "划词", "气泡", "快捷键", "目录", "标签", "收件箱", "辅助功能"]
        case .sourceEditor:
            return ["source", "markdown", "md", "vellum", "vellumlite", "obsidian", "prism", "cursor", "external", "editor", "yaml", "原文", "外部工具", "编辑器", "默认应用", "三模"]
        case .aiModels:
            return ["ai", "llm", "model", "donut", "deepseek", "openai", "anthropic", "gemini", "ollama", "mlx", "api", "key", "slot", "skill", "privacy", "模型", "助手", "密钥", "槽位", "技能", "隐私"]
        case .donutPanel:
            return ["donut", "panel", "floating", "window", "size", "resize", "default", "preset", "percent", "ratio", "double", "click", "甜圈", "悬浮", "面板", "窗口", "尺寸", "缩放", "默认", "预设", "快捷尺寸", "百分比", "屏幕比例", "双击"]
        }
    }

    func matches(_ query: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return true }
        if title.lowercased().contains(q) || group.rawValue.lowercased().contains(q) { return true }
        return searchKeywords.contains(where: { $0.lowercased().contains(q) })
    }
}

/// Native macOS Settings window following Apple Native Design:
/// `NavigationSplitView` sidebar with `22×22pt` gradient icon badges, `.searchable` bilingual filter,
/// and instant-apply `.formStyle(.grouped)` detail forms.
struct FocalMacSettingsView: View {
    @ObservedObject var coordinator: AppCoordinator
    @ObservedObject var desktopClip: DesktopClipCoordinator
    @ObservedObject var launchAtLogin: FocalLaunchAtLoginService
    @ObservedObject var donutStore: FocalDonutStore

    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(FocalDonutDefaults.themePresetUserDefaultsKey) private var themePresetRaw: String = FocalThemePreset.defaultPreset.rawValue
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var selection: FocalSettingsCategory? = .vaultDirectories
    @State private var searchText: String = ""

    private var selectedThemePreset: FocalThemePreset { FocalThemePreset(rawValue: themePresetRaw) ?? .defaultPreset }
    private var themePresetBinding: Binding<FocalThemePreset> {
        Binding(get: { selectedThemePreset }, set: { themePresetRaw = $0.rawValue; donutStore.embeddedConfig.appearance = FocalDonutDefaults.syncedAppearance(forThemePresetRaw: $0.rawValue, current: donutStore.embeddedConfig.appearance) })
    }

    private var filteredCategories: [FocalSettingsCategory] {
        FocalSettingsCategory.allCases.filter { $0.matches(searchText) }
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            sidebarList
                .navigationSplitViewColumnWidth(min: 215, ideal: 228, max: 256)
                .toolbar(removing: .sidebarToggle)
        } detail: {
            detailContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 920, idealWidth: 980, minHeight: 540, idealHeight: 620)
        .onChange(of: filteredCategories) { _, next in
            if let current = selection, !next.contains(current) {
                selection = next.first
            } else if selection == nil {
                selection = next.first
            }
        }
    }

    private var sidebarList: some View {
        List(selection: $selection) {
            ForEach(FocalSettingsGroup.allCases) { group in
                let items = filteredCategories.filter { $0.group == group }
                if !items.isEmpty {
                    Section(group.rawValue) {
                        ForEach(items) { category in
                            sidebarRow(category).tag(category)
                        }
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .searchable(text: $searchText, placement: .sidebar, prompt: "搜索")
        .overlay {
            if filteredCategories.isEmpty {
                ContentUnavailableView.search(text: searchText)
            }
        }
    }

    private func sidebarRow(_ category: FocalSettingsCategory) -> some View {
        HStack(spacing: 9) {
            ZStack {
                RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                    .fill(category.tint.gradient)
                    .overlay(
                        RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.5)
                    )
                Image(systemName: category.symbolName)
                    .font(.system(size: 12, weight: .semibold))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.white)
            }
            .frame(width: 22, height: 22)
            .accessibilityHidden(true)

            Text(category.title)
                .font(.body)
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private var detailContent: some View {
        switch selection ?? .vaultDirectories {
        case .general:
            generalPane
        case .toolbar:
            FocalToolbarSettingsPane(store: .shared)
        case .vaultDirectories:
            VaultDirectoriesSettingsPane(coordinator: coordinator)
        case .vaultFilter:
            VaultFilterSettingsPane(coordinator: coordinator)
        case .desktopClip:
            DesktopClipSettingsPane(coordinator: coordinator, desktopClip: desktopClip)
        case .sourceEditor:
            SourceEditorSettingsPane(store: .shared)
        case .aiModels:
            FocalDonutSettingsView(store: donutStore)
                .navigationTitle("AI 模型与助手")
        case .donutPanel:
            DonutPanelSizeSettingsPane(sizeStore: .shared)
        }
    }

    private var generalPane: some View {
        Form {
            Section("外观") {
                Picker("主题预设", selection: themePresetBinding) { ForEach(FocalThemePreset.allCases) { Text($0.displayName).tag($0) } }.pickerStyle(.segmented)
                LabeledContent("当前色板") {
                    HStack(spacing: 6) {
                        Circle().fill(FocalColorPalette.surface(for: .tier0, scheme: colorScheme, preset: selectedThemePreset)).overlay(Circle().strokeBorder(FocalColorPalette.subtleBorderColor(for: colorScheme, preset: selectedThemePreset), lineWidth: 0.75)).frame(width: 12, height: 12)
                        Circle().fill(FocalColorPalette.accentToken(for: selectedThemePreset).color).frame(width: 12, height: 12)
                        Text(selectedThemePreset.displayName).foregroundStyle(FocalColorPalette.secondaryTextToken(for: selectedThemePreset).color)
                    }
                }
            }

            Section("开机自启与常驻") {
                Toggle("macOS 开机自动启动 Focal", isOn: Binding(
                    get: { launchAtLogin.isEnabled },
                    set: { launchAtLogin.setEnabled($0) }
                ))
                LabeledContent("当前状态") {
                    Text(launchAtLogin.statusDescription)
                        .foregroundStyle(.secondary)
                }
                HStack {
                    Button("打开系统「登录项」设置") {
                        launchAtLogin.openLoginItemsSettings()
                    }
                    Spacer()
                    Button("刷新状态") {
                        launchAtLogin.refreshStatus()
                    }
                }
            }

            Section("桌面剪藏协同") {
                LabeledContent("全局热键") {
                    Text("⌥⇧S（桌面剪藏） · ⌘⇧Space（QuickHUD）")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }
                LabeledContent("后台常驻") {
                    Text("关闭主窗口后菜单栏与剪藏子系统仍保持运行")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .tint(FocalColorPalette.accentToken(for: selectedThemePreset).color)
        .navigationTitle("通用与启动")
    }
}
#endif
