import Foundation

/// Five-state task lifecycle defined in CHARTER.md §4.
public enum TaskStatus: String, Sendable, Equatable, Hashable, Codable, CaseIterable {
    case todo
    case doing
    case blocked
    case done
    case canceled

    public var dslToken: String {
        switch self {
        case .todo: return "[ ]"
        case .doing: return "[-]"
        case .blocked: return "[!]"
        case .done: return "[x]"
        case .canceled: return "[~]"
        }
    }

    public init?(dslToken: String) {
        switch dslToken {
        case "[ ]": self = .todo
        case "[-]": self = .doing
        case "[!]": self = .blocked
        case "[x]": self = .done
        case "[~]": self = .canceled
        default: return nil
        }
    }
}
