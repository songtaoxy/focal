import SwiftUI
import DonutKit

/// Native grouped settings section for privacy circuit-breaker toggles, confirmation policy, and assistant appearance.
struct FocalDonutPrivacyAppearanceSection: View {
    @ObservedObject var store: FocalDonutStore

    private var localOnlyBinding: Binding<Bool> {
        Binding(
            get: { store.embeddedConfig.privacy == .localOnly },
            set: { store.embeddedConfig.privacy = $0 ? .localOnly : .standard }
        )
    }

    var body: some View {
        Form {
            Section("隐私熔断与安全回写") {
                DonutSettingsLabeledRow(
                    "允许 #private 路由至本机",
                    subtitle: "开启后含 #private / @local 的任务交由 127.0.0.1 回环模型处理；关闭时物理阻断外发"
                ) {
                    Toggle("", isOn: $store.allowLocalForPrivate)
                        .labelsHidden()
                }

                DonutSettingsLabeledRow(
                    "仅本地模式",
                    subtitle: "启用后路由层阻断一切非 loopback 请求"
                ) {
                    Toggle("", isOn: localOnlyBinding)
                        .labelsHidden()
                }

                DonutSettingsLabeledRow(
                    "回写前确认提案",
                    subtitle: "写回任务列表前先展示确认提案卡并支持撤销"
                ) {
                    Toggle("", isOn: $store.embeddedConfig.confirmBeforeApply)
                        .labelsHidden()
                }
            }

            Section("外观主题") {
                DonutSettingsLabeledRow(
                    "助手抽屉主题",
                    subtitle: "白瓷 / 米纸 / 夜墨 / 冰雾（浅色系统下即时生效）"
                ) {
                    Picker("外观", selection: $store.embeddedConfig.appearance) {
                        ForEach(DonutAppearanceMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    #if os(macOS)
                    .frame(width: 240)
                    #endif
                }
            }
            DonutTriggerAppearanceSettingsSection(
                config: $store.embeddedConfig.triggerAppearance,
                appearance: store.embeddedConfig.appearance,
                previewState: .idle
            )
        }
        .formStyle(.grouped)
    }
}
