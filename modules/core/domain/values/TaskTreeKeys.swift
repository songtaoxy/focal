import Foundation

/// Path C naming and fractional ordering utilities for `<slug>--<id>.md` task files.
public enum TaskTreeKeys {
    public static let maxRecommendedDepth = 12
    public static let defaultOrderStep = 1000

    /// Generates a stable filesystem-safe slug from a task title (never auto-renamed after creation).
    public static func slugify(_ title: String, maxLength: Int = 40) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return "task" }
        var out = ""
        var prevDash = false
        for scalar in trimmed.unicodeScalars {
            let isAsciiAlphaNum = (scalar.value >= 97 && scalar.value <= 122) || (scalar.value >= 48 && scalar.value <= 57)
            let isCJK = (scalar.value >= 0x4E00 && scalar.value <= 0x9FFF)
            if isAsciiAlphaNum || isCJK {
                out.unicodeScalars.append(scalar)
                prevDash = false
            } else if !prevDash && !out.isEmpty {
                out.append("-")
                prevDash = true
            }
            if out.count >= maxLength { break }
        }
        while out.hasSuffix("-") { out.removeLast() }
        return out.isEmpty ? "task" : out
    }

    /// Formats the canonical Path C filename `<slug>--<id>.md`.
    public static func fileName(title: String, anchorID: AnchorID) -> String {
        "\(slugify(title))--\(anchorID.rawValue).md"
    }

    /// Formats the canonical Path C filename using an existing slug.
    public static func fileName(slug: String, anchorID: AnchorID) -> String {
        let clean = slug.isEmpty ? "task" : slug
        return "\(clean)--\(anchorID.rawValue).md"
    }

    /// Extracts the `AnchorID` suffix from `<slug>--<id>.md` or `<id>.md` filenames.
    public static func extractAnchorID(fromFileName fileName: String) -> AnchorID? {
        let base = (fileName as NSString).lastPathComponent
        guard base.hasSuffix(".md"), !base.hasPrefix("_") else { return nil }
        let stem = String(base.dropLast(3))
        if let range = stem.range(of: "--", options: .backwards) {
            let candidate = String(stem[range.upperBound...])
            return AnchorID(rawValue: candidate)
        }
        return AnchorID(rawValue: stem)
    }

    /// Formats an archive relative path `archive/YYYY-MM/<fileName>` (flat monthly bucket).
    public static func archivePath(archiveDir: String = "archive", month: String, fileName: String) -> String {
        let dir = archiveDir.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let base = (fileName as NSString).lastPathComponent
        return "\(dir)/\(month)/\(base)"
    }

    /// Computes a sortable numeric order key string midway between two optional neighbor keys.
    public static func orderKeyBetween(_ before: String?, _ after: String?) -> String {
        let lo = before.flatMap(Double.init) ?? 0.0
        let hi: Double
        if let after, let val = Double(after) {
            hi = val
        } else {
            return formatOrder(lo + Double(defaultOrderStep))
        }
        if hi <= lo { return formatOrder(lo + 0.001) }
        return formatOrder((lo + hi) * 0.5)
    }

    /// Normalizes a numeric order value to a compact string.
    public static func formatOrder(_ value: Double) -> String {
        if value == value.rounded(.towardZero) && abs(value) < 1e12 {
            return String(Int64(value))
        }
        var text = String(format: "%.6f", value)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text
    }

    /// Returns true if a relative path belongs to the Path C inbox directory or legacy `inbox.md`.
    public static func isInboxPath(_ relativePath: String) -> Bool {
        let clean = relativePath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return clean == "inbox" || clean.hasPrefix("inbox/") || clean == "inbox.md"
    }

    /// Returns true if a relative path belongs to the archive bucket directory.
    public static func isArchivePath(_ relativePath: String, archiveDir: String = "archive") -> Bool {
        let clean = relativePath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let dir = archiveDir.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return clean == dir || clean.hasPrefix("\(dir)/")
    }
}
