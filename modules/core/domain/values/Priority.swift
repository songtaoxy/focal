import Foundation

/// Four-level task priority defined in CHARTER.md §4 (`!p0`~`!p3`).
public enum Priority: String, Sendable, Equatable, Hashable, Codable, CaseIterable, Comparable {
    case p0
    case p1
    case p2
    case p3

    public var rank: Int {
        switch self {
        case .p0: return 0
        case .p1: return 1
        case .p2: return 2
        case .p3: return 3
        }
    }

    public var dslToken: String {
        "!\(rawValue)"
    }

    public init?(dslToken: String) {
        switch dslToken {
        case "!p0": self = .p0
        case "!p1": self = .p1
        case "!p2": self = .p2
        case "!p3": self = .p3
        default: return nil
        }
    }

    public static func < (lhs: Priority, rhs: Priority) -> Bool {
        lhs.rank < rhs.rank
    }
}
