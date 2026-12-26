#if os(macOS)
import FocalCore
import SwiftUI

/// Native three-section macOS Settings pane for configuring Donut's floating panel size and presets.
struct DonutPanelSizeSettingsPane: View {
    @ObservedObject var sizeStore: MacDonutPanelSizeStore

    @State private var creationMode: DonutPanelPresetCreationMode = .explicit
    @State private var explicitWidth: Double = DonutPanelSizeBounds.defaultWidth
    @State private var explicitHeight: Double = DonutPanelSizeBounds.defaultHeight
    @State private var widthPercent: Double = DonutPanelSizeBounds.defaultWidthPercent
    @State private var heightPercent: Double = DonutPanelSizeBounds.defaultHeightPercent
    @State private var presetName: String = ""

    private static let integerFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .none
        formatter.maximumFractionDigits = 0
        formatter.usesGroupingSeparator = false
        return formatter
    }()

    private var screenSize: DonutPanelSize {
        sizeStore.activeScreenSize
    }

    private var resolvedPercentPreview: DonutPanelSize {
        DonutPanelSizeBounds.resolvedSize(
            widthPercent: widthPercent,
            heightPercent: heightPercent,
            screenSize: screenSize
        )
    }

    var body: some View {
        Form {
            defaultSizeSection
            createPresetSection
            existingPresetsSection
        }
        .formStyle(.grouped)
        .navigationTitle("甜圈悬浮面板")
        .onAppear {
            explicitWidth = sizeStore.defaultSize.width
            explicitHeight = sizeStore.defaultSize.height
        }
    }

    private var defaultSizeSection: some View {
        Section {
            Stepper(
                value: Binding(
                    get: { sizeStore.defaultSize.width },
                    set: { sizeStore.setDefaultSize(DonutPanelSize(width: $0, height: sizeStore.defaultSize.height)) }
                ),
                in: DonutPanelSizeBounds.minWidth...DonutPanelSizeBounds.maxWidth,
                step: 20
            ) {
                LabeledContent("默认宽度") {
                    Text("\(Int(sizeStore.defaultSize.width.rounded())) pt")
                        .monospacedDigit()
                }
            }

            Stepper(
                value: Binding(
                    get: { sizeStore.defaultSize.height },
                    set: { sizeStore.setDefaultSize(DonutPanelSize(width: sizeStore.defaultSize.width, height: $0)) }
                ),
                in: DonutPanelSizeBounds.minHeight...DonutPanelSizeBounds.maxHeight,
                step: 20
            ) {
                LabeledContent("默认高度") {
                    Text("\(Int(sizeStore.defaultSize.height.rounded())) pt")
                        .monospacedDigit()
                }
            }

            HStack {
                Button("将当前尺寸设为默认（\(Int(sizeStore.currentSize.width.rounded())) × \(Int(sizeStore.currentSize.height.rounded()))）") {
                    sizeStore.setDefaultSize(sizeStore.currentSize)
                }
                Spacer()
                Button("立即应用默认尺寸") {
                    sizeStore.applySize(sizeStore.defaultSize, animate: true)
                }
                .buttonStyle(.bordered)
            }
        } header: {
            Text("默认面板尺寸")
        } footer: {
            Text("支持四边自由拖拽缩放与拖动定位；双击顶部空白区可在默认尺寸与上次手动尺寸间往返切换。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var createPresetSection: some View {
        Section("快捷尺寸设置") {
            Picker("创建模式", selection: $creationMode) {
                ForEach(DonutPanelPresetCreationMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)

            switch creationMode {
            case .explicit:
                explicitSizeInputs
            case .current:
                LabeledContent("当前面板尺寸") {
                    Text(sizeStore.currentSize.formattedSummary)
                        .font(.body.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            case .screenPercent:
                screenPercentInputs
            }

            HStack {
                TextField("尺寸名称（留空自动命名）", text: $presetName)
                Button("保存为快捷尺寸") {
                    savePreset()
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }

    private var explicitSizeInputs: some View {
        Group {
            dimensionRow(
                label: "宽度 (pt)",
                value: $explicitWidth,
                range: DonutPanelSizeBounds.minWidth...DonutPanelSizeBounds.maxWidth
            )
            dimensionRow(
                label: "高度 (pt)",
                value: $explicitHeight,
                range: DonutPanelSizeBounds.minHeight...DonutPanelSizeBounds.maxHeight
            )
        }
    }

    private var screenPercentInputs: some View {
        Group {
            HStack {
                Text("宽度比例")
                Slider(value: $widthPercent, in: DonutPanelSizeBounds.minPercent...DonutPanelSizeBounds.maxPercent, step: 1)
                Text("\(Int(widthPercent.rounded()))%")
                    .monospacedDigit()
                    .frame(width: 44, alignment: .trailing)
            }
            HStack {
                Text("高度比例")
                Slider(value: $heightPercent, in: DonutPanelSizeBounds.minPercent...DonutPanelSizeBounds.maxPercent, step: 1)
                Text("\(Int(heightPercent.rounded()))%")
                    .monospacedDigit()
                    .frame(width: 44, alignment: .trailing)
            }
            Text("按当前屏幕计算：\(resolvedPercentPreview.formattedSummary)（已受最小/最大尺寸保护）")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var existingPresetsSection: some View {
        Section("已有快捷尺寸") {
            ForEach(sizeStore.allPresets) { preset in
                presetRow(preset)
            }
        }
    }

    private func presetRow(_ preset: DonutPanelSizePreset) -> some View {
        let isDefault = sizeStore.isDefaultPreset(preset)
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(preset.name).font(.body.weight(.medium))
                    if isDefault { badge("当前默认", tint: .accentColor) }
                    if preset.isBuiltIn { badge("内置", tint: .secondary) }
                    if preset.isPercentageBased { badge("比例", tint: .teal) }
                }
                Text(preset.summary(screenSize: screenSize))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("应用") {
                sizeStore.applyPreset(preset, animate: true)
            }
            .buttonStyle(.bordered)
            Button("设为默认") {
                sizeStore.setDefaultPreset(preset)
            }
            .disabled(isDefault)
            if !preset.isBuiltIn {
                Button(role: .destructive) {
                    sizeStore.removeCustomPreset(id: preset.id)
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
                .help("删除此自定义快捷尺寸")
            }
        }
        .padding(.vertical, 2)
    }

    private func dimensionRow(label: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        HStack {
            Text(label)
            Spacer()
            TextField(label, value: value, formatter: Self.integerFormatter)
                .font(.body.monospacedDigit())
                .multilineTextAlignment(.trailing)
                .frame(width: 72)
                .accessibilityLabel(label)
            Stepper("", value: value, in: range, step: 20)
                .labelsHidden()
        }
    }

    private func badge(_ text: String, tint: Color) -> some View {
        Text(text)
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .foregroundStyle(tint)
            .background(Capsule().fill(tint.opacity(0.14)))
    }

    private func savePreset() {
        switch creationMode {
        case .explicit:
            let w = DonutPanelSizeBounds.clampWidth(explicitWidth)
            let h = DonutPanelSizeBounds.clampHeight(explicitHeight)
            explicitWidth = w
            explicitHeight = h
            sizeStore.addExplicitPreset(name: presetName, width: w, height: h)
        case .current:
            sizeStore.addCurrentPreset(name: presetName)
        case .screenPercent:
            sizeStore.addPercentPreset(name: presetName, widthPercent: widthPercent, heightPercent: heightPercent)
        }
        presetName = ""
    }
}
#endif
