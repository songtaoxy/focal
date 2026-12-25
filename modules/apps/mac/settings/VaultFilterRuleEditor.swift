#if os(macOS)
import FocalCore
import SwiftUI

/// Reusable list editor for plain path/name ignore entries and regex exclusion patterns
/// with real-time `NSRegularExpression` syntax validation.
struct VaultFilterRuleEditor: View {
    let title: String
    let subtitle: String
    let placeholder: String
    @Binding var items: [String]
    var isRegex: Bool = false

    @State private var draftText: String = ""

    private var draftValidation: RegexValidationResult? {
        guard isRegex else { return nil }
        let trimmed = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return CompiledVaultFilter.validateRegex(trimmed)
    }

    private var canAdd: Bool {
        let trimmed = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        if let validation = draftValidation {
            return validation.isValid
        }
        return true
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 8) {
                TextField(placeholder, text: $draftText)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(.caption, design: isRegex ? .monospaced : .default))
                    .onSubmit(addDraft)

                Button("添加", action: addDraft)
                    .controlSize(.small)
                    .disabled(!canAdd)
            }

            if let validation = draftValidation, !validation.isValid, let error = validation.errorMessage {
                Label("正则语法错误：\(error)", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            if items.isEmpty {
                Text("暂无规则")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .padding(.vertical, 2)
            } else {
                ForEach(items, id: \.self) { entry in
                    ruleRow(entry)
                }
            }
        }
        .padding(.vertical, 2)
    }

    private func ruleRow(_ entry: String) -> some View {
        let validation = isRegex ? CompiledVaultFilter.validateRegex(entry) : nil
        let isInvalid = validation?.isValid == false
        return HStack(spacing: 8) {
            Image(systemName: isInvalid
                  ? "exclamationmark.triangle.fill"
                  : (isRegex ? "chevron.left.forwardslash.chevron.right" : "minus.circle"))
                .font(.caption)
                .foregroundStyle(isInvalid ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))

            VStack(alignment: .leading, spacing: 1) {
                Text(entry)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(isInvalid ? AnyShapeStyle(.red) : AnyShapeStyle(.primary))
                    .lineLimit(1)
                if isInvalid, let error = validation?.errorMessage {
                    Text(error)
                        .font(.caption2)
                        .foregroundStyle(.red)
                }
            }

            Spacer()

            Button(role: .destructive) {
                var next = items
                next.removeAll { $0 == entry }
                items = next
            } label: {
                Image(systemName: "trash")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("删除规则")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
            isInvalid ? Color.red.opacity(0.08) : Color.secondary.opacity(0.08),
            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
        )
    }

    private func addDraft() {
        var normalized = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !isRegex {
            normalized = normalized.replacingOccurrences(of: "\\", with: "/")
            while normalized.hasPrefix("./") { normalized.removeFirst(2) }
            while normalized.hasPrefix("/") { normalized.removeFirst() }
            while normalized.hasSuffix("/") { normalized.removeLast() }
        }
        guard !normalized.isEmpty else { return }
        if isRegex && !CompiledVaultFilter.validateRegex(normalized).isValid {
            return
        }
        if !items.contains(where: { isRegex ? $0 == normalized : $0 == normalized }) {
            var next = items
            next.append(normalized)
            items = next
        }
        draftText = ""
    }
}

/// Live path evaluation bar showing whether a sample relative path is kept or excluded and why.
struct VaultFilterPreviewBar: View {
    let config: VaultFilterConfig

    @State private var samplePath: String = "areas/work/demo.md"
    @State private var isDirectory: Bool = false

    private var preview: VaultFilterPreviewResult {
        CompiledVaultFilter(config: config).evaluatePreviewPath(samplePath, isDirectory: isDirectory)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("即时路径试算")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Picker("类型", selection: $isDirectory) {
                    Text("文件").tag(false)
                    Text("目录").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 110)
            }

            HStack(spacing: 8) {
                TextField("输入相对路径，如 node_modules/a.js 或 .build", text: $samplePath)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(.caption, design: .monospaced))

                HStack(spacing: 4) {
                    Image(systemName: preview.isExcluded ? "xmark.shield.fill" : "checkmark.shield.fill")
                        .font(.caption)
                    Text(preview.isExcluded ? "已排除" : "已放行")
                        .font(.caption.weight(.semibold))
                }
                .foregroundStyle(preview.isExcluded ? .orange : .green)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(
                    (preview.isExcluded ? Color.orange : Color.green).opacity(0.12),
                    in: Capsule()
                )
            }

            Text("命中原因：\(preview.reasonDescription)")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }
}
#endif
