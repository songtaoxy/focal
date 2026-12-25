#if os(macOS)
import FocalCore
import SwiftUI

/// Reusable grouped-Form sections for editing a `VaultFilterConfig` with live regex validation
/// and instant path preview evaluation.
struct VaultFilterRuleSections: View {
    @Binding var config: VaultFilterConfig
    let previewConfig: VaultFilterConfig
    let headerPrefix: String

    var body: some View {
        Section("\(headerPrefix)基础选项") {
            Toggle("跳过隐藏文件与目录（.开头）", isOn: fieldBinding(\.skipHiddenItems))
        }

        Section("\(headerPrefix)忽略清单") {
            VaultFilterRuleEditor(
                title: "具体忽略目录",
                subtitle: "匹配目录名或相对路径前缀（如 node_modules、archive/old）",
                placeholder: "输入目录名或路径，回车添加",
                items: fieldBinding(\.ignoredDirectories)
            )
            VaultFilterRuleEditor(
                title: "具体忽略文件",
                subtitle: "匹配文件名或完整相对路径（如 .DS_Store、tmp/draft.md）",
                placeholder: "输入文件名或路径，回车添加",
                items: fieldBinding(\.ignoredFiles)
            )
        }

        Section("\(headerPrefix)正则表达式") {
            VaultFilterRuleEditor(
                title: "目录排除正则",
                subtitle: "使用 NSRegularExpression 语法实时校验，匹配目录名或相对路径",
                placeholder: "如 ^_backup|\\.(tmp|cache)$",
                items: fieldBinding(\.directoryRegexPatterns),
                isRegex: true
            )
            VaultFilterRuleEditor(
                title: "文件排除正则",
                subtitle: "使用 NSRegularExpression 语法实时校验，匹配文件名或相对路径",
                placeholder: "如 \\.bak$|~",
                items: fieldBinding(\.fileRegexPatterns),
                isRegex: true
            )
        }

        Section("路径试算") {
            VaultFilterPreviewBar(config: previewConfig)
        }
    }

    private func fieldBinding<Value>(_ keyPath: WritableKeyPath<VaultFilterConfigDraft, Value>) -> Binding<Value> {
        Binding(
            get: { VaultFilterConfigDraft(config)[keyPath: keyPath] },
            set: { newValue in
                var draft = VaultFilterConfigDraft(config)
                draft[keyPath: keyPath] = newValue
                config = draft.toConfig()
            }
        )
    }
}

private struct VaultFilterConfigDraft {
    var mode: VaultFilterMode
    var skipHiddenItems: Bool
    var ignoredDirectories: [String]
    var ignoredFiles: [String]
    var directoryRegexPatterns: [String]
    var fileRegexPatterns: [String]

    init(_ config: VaultFilterConfig) {
        mode = config.mode
        skipHiddenItems = config.skipHiddenItems
        ignoredDirectories = config.ignoredDirectories
        ignoredFiles = config.ignoredFiles
        directoryRegexPatterns = config.directoryRegexPatterns
        fileRegexPatterns = config.fileRegexPatterns
    }

    func toConfig() -> VaultFilterConfig {
        VaultFilterConfig(
            mode: mode,
            skipHiddenItems: skipHiddenItems,
            ignoredDirectories: ignoredDirectories,
            ignoredFiles: ignoredFiles,
            directoryRegexPatterns: directoryRegexPatterns,
            fileRegexPatterns: fileRegexPatterns
        )
    }
}
#endif
