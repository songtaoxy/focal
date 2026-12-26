#if os(macOS)
import FocalCore
import FocalDesign

/// Pure adaptive color mapping helpers for task management pills in the inspector.
enum TaskManagementTintHelpers {
    static func typeTint(for type: TaskKindType) -> FocalAdaptiveColor {
        switch type {
        case .epic: return FocalColorPalette.privateFence
        case .milestone: return FocalColorPalette.priorityP1
        case .feature: return FocalColorPalette.statusDoing
        case .task: return FocalColorPalette.neutralTag
        case .bug: return FocalColorPalette.statusBlocked
        case .research: return FocalColorPalette.localFence
        case .ops: return FocalColorPalette.priorityP2
        case .meeting: return FocalColorPalette.secondaryText
        case .doc: return FocalColorPalette.statusDone
        }
    }

    static func riskTint(for risk: RiskLevel) -> FocalAdaptiveColor {
        switch risk {
        case .high: return FocalColorPalette.statusBlocked
        case .medium: return FocalColorPalette.priorityP1
        case .low: return FocalColorPalette.statusDone
        }
    }

    static func progressTint(for progress: Int, status: TaskStatus) -> FocalAdaptiveColor {
        if progress >= 100 { return FocalColorPalette.statusDone }
        if status == .blocked { return FocalColorPalette.statusBlocked }
        if status == .canceled { return FocalColorPalette.tertiaryText }
        return progress > 0 ? FocalColorPalette.statusDoing : FocalColorPalette.secondaryText
    }
}
#endif
