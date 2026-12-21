import FocalCore
import SwiftUI

/// Pure semantic mapping specification for the five-state task glyph.
public enum TaskStatusGlyphSpec: Sendable {
    public static func symbolName(for status: TaskStatus) -> String {
        switch status {
        case .todo: return "circle"
        case .doing: return "circle.lefthalf.filled"
        case .blocked: return "exclamationmark.circle.fill"
        case .done: return "checkmark.circle.fill"
        case .canceled: return "minus.circle.fill"
        }
    }

    public static func accessibilityLabel(for status: TaskStatus) -> String {
        switch status {
        case .todo: return "待办"
        case .doing: return "进行中"
        case .blocked: return "阻塞"
        case .done: return "已完成"
        case .canceled: return "已取消"
        }
    }

    /// Deterministic click/tap progression used by interactive status glyphs.
    public static func nextStatus(after status: TaskStatus) -> TaskStatus {
        switch status {
        case .todo: return .doing
        case .doing: return .done
        case .blocked: return .doing
        case .done: return .todo
        case .canceled: return .todo
        }
    }
}

/// Interactive five-state task status icon with spring motion and cross-platform haptics.
public struct TaskStatusGlyph: View {
    public let status: TaskStatus
    public let size: CGFloat
    public let onSelect: ((TaskStatus) -> Void)?

    @State private var isPressed = false

    public init(
        status: TaskStatus,
        size: CGFloat = 18,
        onSelect: ((TaskStatus) -> Void)? = nil
    ) {
        self.status = status
        self.size = size
        self.onSelect = onSelect
    }

    public var body: some View {
        let color = FocalColorPalette.statusColor(for: status)
        let glyph = Image(systemName: TaskStatusGlyphSpec.symbolName(for: status))
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(color)
            .symbolRenderingMode(.hierarchical)
            .contentTransition(.symbolEffect(.replace))
            .scaleEffect(isPressed ? 0.86 : 1.0)
            .frame(width: max(24, size + 6), height: max(24, size + 6), alignment: .center)

        if let onSelect {
            Button {
                let next = TaskStatusGlyphSpec.nextStatus(after: status)
                FocalHaptics.playStatusChange(to: next)
                withAnimation(FocalSprings.snappy) {
                    isPressed = true
                    onSelect(next)
                }
                withAnimation(FocalSprings.snappy.delay(0.06)) {
                    isPressed = false
                }
            } label: {
                glyph
            }
            .buttonStyle(.plain)
            .contentShape(Circle())
            .accessibilityLabel(TaskStatusGlyphSpec.accessibilityLabel(for: status))
            .accessibilityHint("点击切换任务状态")
        } else {
            glyph
                .accessibilityLabel(TaskStatusGlyphSpec.accessibilityLabel(for: status))
        }
    }
}
