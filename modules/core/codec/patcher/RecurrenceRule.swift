import Foundation

/// Timezone-independent Gregorian calendar date (`YYYY-MM-DD`) for deterministic recurrence and retention math.
public struct FocalCalendarDate: Sendable, Equatable, Hashable, Comparable, Codable {
    public let year: Int
    public let month: Int
    public let day: Int

    public init?(year: Int, month: Int, day: Int) {
        guard (1...9999).contains(year),
              (1...12).contains(month),
              (1...Self.daysInMonth(year: year, month: month)).contains(day) else {
            return nil
        }
        self.year = year
        self.month = month
        self.day = day
    }

    /// Parses a strict `YYYY-MM-DD` date string.
    public init?(isoString: String) {
        let bytes = Array(isoString.utf8)
        guard bytes.count == 10,
              bytes[4] == 0x2D,
              bytes[7] == 0x2D,
              let y = Self.parseDigits(bytes, start: 0, length: 4),
              let m = Self.parseDigits(bytes, start: 5, length: 2),
              let d = Self.parseDigits(bytes, start: 8, length: 2) else {
            return nil
        }
        self.init(year: y, month: m, day: d)
    }

    /// Parses the leading `YYYY-MM-DD` prefix from `YYYY-MM-DD` or `YYYY-MM-DDTHH:MM...`, returning any trailing suffix verbatim.
    public static func splitDateAndSuffix(_ raw: String) -> (date: FocalCalendarDate, suffix: String)? {
        guard raw.utf8.count >= 10 else { return nil }
        let idx = raw.utf8.index(raw.utf8.startIndex, offsetBy: 10)
        let prefix = String(raw[..<idx])
        guard let date = FocalCalendarDate(isoString: prefix) else { return nil }
        return (date, String(raw[idx...]))
    }

    public var isoString: String {
        String(format: "%04d-%02d-%02d", year, month, day)
    }

    public var monthKey: String {
        String(format: "%04d-%02d", year, month)
    }

    /// Days elapsed since 1970-01-01 (Howard Hinnant's civil-to-days algorithm).
    public var daysSinceEpoch: Int {
        let y = year - (month <= 2 ? 1 : 0)
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let mp = month > 2 ? month - 3 : month + 9
        let doy = (153 * mp + 2) / 5 + day - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146_097 + doe - 719_468
    }

    /// Constructs a Gregorian date from days since 1970-01-01.
    public static func fromDaysSinceEpoch(_ days: Int) -> FocalCalendarDate {
        let z = days + 719_468
        let era = (z >= 0 ? z : z - 146_096) / 146_097
        let doe = z - era * 146_097
        let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365
        let y = yoe + era * 400
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let d = doy - (153 * mp + 2) / 5 + 1
        let m = mp < 10 ? mp + 3 : mp - 9
        let finalYear = y + (m <= 2 ? 1 : 0)
        return FocalCalendarDate(year: finalYear, month: m, day: d)!
    }

    /// ISO 8601 weekday: `1` = Monday through `7` = Sunday.
    public var isoWeekday: Int {
        ((daysSinceEpoch + 3) % 7 + 7) % 7 + 1
    }

    public func addingDays(_ days: Int) -> FocalCalendarDate {
        Self.fromDaysSinceEpoch(daysSinceEpoch + days)
    }

    /// Adds whole calendar months, clamping the day to the target month's length (e.g., Jan 31 -> Feb 28/29).
    public func addingMonths(_ months: Int) -> FocalCalendarDate {
        let total = year * 12 + (month - 1) + months
        let newYear = total >= 0 ? total / 12 : (total - 11) / 12
        let newMonth = total - newYear * 12 + 1
        let clampedDay = min(day, Self.daysInMonth(year: newYear, month: newMonth))
        return FocalCalendarDate(year: newYear, month: newMonth, day: clampedDay)!
    }

    /// Signed calendar day delta (`other - self`).
    public func daysUntil(_ other: FocalCalendarDate) -> Int {
        other.daysSinceEpoch - daysSinceEpoch
    }

    public static func < (lhs: FocalCalendarDate, rhs: FocalCalendarDate) -> Bool {
        lhs.daysSinceEpoch < rhs.daysSinceEpoch
    }

    public static func isLeapYear(_ year: Int) -> Bool {
        (year % 4 == 0 && year % 100 != 0) || (year % 400 == 0)
    }

    public static func daysInMonth(year: Int, month: Int) -> Int {
        switch month {
        case 1, 3, 5, 7, 8, 10, 12: return 31
        case 4, 6, 9, 11: return 30
        case 2: return isLeapYear(year) ? 29 : 28
        default: return 0
        }
    }

    private static func parseDigits(_ bytes: [UInt8], start: Int, length: Int) -> Int? {
        var value = 0
        for i in start..<(start + length) {
            let b = bytes[i]
            guard b >= 0x30 && b <= 0x39 else { return nil }
            value = value * 10 + Int(b - 0x30)
        }
        return value
    }
}

/// Strongly typed `rec:` recurrence rule defined in CHARTER.md §4.
public enum RecurrenceRule: Sendable, Equatable, Hashable, Codable {
    case daily
    case weekly
    case weekdays
    case monthly
    case everyDays(Int)
    case everyWeeks(Int)

    /// Parses a `rec:` token value (accepts optional `rec:` prefix, case-insensitive).
    public static func parse(_ raw: String) -> RecurrenceRule? {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if trimmed.hasPrefix("rec:") {
            trimmed.removeFirst(4)
        }
        guard !trimmed.isEmpty else { return nil }

        switch trimmed {
        case "daily":
            return .daily
        case "weekly":
            return .weekly
        case "weekdays":
            return .weekdays
        case "monthly":
            return .monthly
        default:
            guard trimmed.hasPrefix("every:") else { return nil }
            let spec = trimmed.dropFirst(6)
            guard let unit = spec.last, spec.count >= 2 else { return nil }
            let digits = spec.dropLast()
            guard digits.allSatisfy({ $0 >= "0" && $0 <= "9" }),
                  let count = Int(digits),
                  count >= 1 else {
                return nil
            }
            switch unit {
            case "d": return .everyDays(count)
            case "w": return .everyWeeks(count)
            default: return nil
            }
        }
    }

    /// Canonical lowercase DSL value (without `rec:` prefix).
    public var canonicalToken: String {
        switch self {
        case .daily: return "daily"
        case .weekly: return "weekly"
        case .weekdays: return "weekdays"
        case .monthly: return "monthly"
        case .everyDays(let n): return "every:\(n)d"
        case .everyWeeks(let n): return "every:\(n)w"
        }
    }

    /// Computes the next occurrence strictly after `base` deterministically.
    public func nextDate(from base: FocalCalendarDate) -> FocalCalendarDate {
        switch self {
        case .daily:
            return base.addingDays(1)
        case .weekly:
            return base.addingDays(7)
        case .weekdays:
            switch base.isoWeekday {
            case 5: return base.addingDays(3) // Fri -> Mon
            case 6: return base.addingDays(2) // Sat -> Mon
            default: return base.addingDays(1) // Mon-Thu, Sun -> next day
            }
        case .monthly:
            return base.addingMonths(1)
        case .everyDays(let n):
            return base.addingDays(n)
        case .everyWeeks(let n):
            return base.addingDays(n * 7)
        }
    }

    /// Advances an ISO date (or `YYYY-MM-DDTHH:MM` timestamp) preserving any suffix verbatim.
    public func nextDateString(from raw: String) -> String? {
        guard let parts = FocalCalendarDate.splitDateAndSuffix(raw) else { return nil }
        return nextDate(from: parts.date).isoString + parts.suffix
    }
}
