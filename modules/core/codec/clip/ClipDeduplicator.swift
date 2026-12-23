import CryptoKit
import Foundation

/// Pure Swift 6 SHA-256 deduplicator matching `desktop-clip-md`'s 3-tier duplicate check
/// (10-field canonical fingerprint, normalized Markdown body hash, and target directory `.md` scan).
public enum ClipDeduplicator: Sendable {
    public static let maxSavedEntries = 500

    /// Computes lowercase hex SHA-256 over the canonical 10-field JSON fingerprint.
    public static func computeFingerprint(_ input: ClipFingerprintInput) -> String {
        let json = computeCanonicalFingerprintJSON(input)
        return sha256Hex(Data(json.utf8))
    }

    /// Builds deterministic canonical JSON with exact key order matching `web-clip-md/src/core/dedup.js`.
    public static func computeCanonicalFingerprintJSON(_ input: ClipFingerprintInput) -> String {
        let contextVal = input.includeContext ? normalizeText(input.context) : ""
        let sortedTags = normalizeSortedTags(input.tags)
        let dirMode = normalizeText(input.dirMode.isEmpty ? ClipDirectoryMode.flat.rawValue : input.dirMode)
        let tagsJSON = "[\(sortedTags.map(encodeJSONString).joined(separator: ","))]"

        return "{" + [
            "\"sourceUrl\":\(encodeJSONString(normalizeText(input.sourceUrl)))",
            "\"excerpt\":\(encodeJSONString(normalizeText(input.excerpt)))",
            "\"includeContext\":\(input.includeContext ? "true" : "false")",
            "\"context\":\(encodeJSONString(contextVal))",
            "\"thought\":\(encodeJSONString(normalizeText(input.thought)))",
            "\"title\":\(encodeJSONString(normalizeText(input.title)))",
            "\"slug\":\(encodeJSONString(normalizeText(input.slug)))",
            "\"tags\":\(tagsJSON)",
            "\"dirMode\":\(encodeJSONString(dirMode))",
            "\"quoteExcerpt\":\(input.quoteExcerpt ? "true" : "false")",
        ].joined(separator: ",") + "}"
    }

    /// Strips YAML Frontmatter from a Markdown document and returns only the body text.
    public static func extractMarkdownBody(fromDocument doc: String) -> String {
        var normalized = doc
        if normalized.hasPrefix("\u{FEFF}") {
            normalized.removeFirst()
        }
        normalized = normalized
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        let lines = normalized.split(separator: "\n", omittingEmptySubsequences: false)
        if let first = lines.first,
           first.trimmingCharacters(in: .whitespaces) == "---",
           lines.count > 1,
           let closeIdx = lines[1...].firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) {
            return lines[(closeIdx + 1)...].joined(separator: "\n")
        }
        return normalized
    }

    /// Normalizes trailing line spaces and consecutive blank lines before body hashing.
    public static func normalizeMarkdownBody(_ body: String) -> String {
        var text = body
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        text = text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        var resultLines: [String] = []
        var previousWasEmpty = true
        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: false) {
            var line = String(rawLine)
            while let last = line.last, last == " " || last == "\t" {
                line.removeLast()
            }
            if line.isEmpty {
                if !previousWasEmpty {
                    resultLines.append("")
                    previousWasEmpty = true
                }
            } else {
                resultLines.append(line)
                previousWasEmpty = false
            }
        }
        while let last = resultLines.last, last.isEmpty {
            resultLines.removeLast()
        }
        return resultLines.joined(separator: "\n")
    }

    /// Computes SHA-256 hex of a Markdown document's normalized body (excluding YAML Frontmatter).
    public static func computeNormalizedBodyHash(fromDocument doc: String) -> String {
        let normalized = normalizeMarkdownBody(extractMarkdownBody(fromDocument: doc))
        guard !normalized.isEmpty else { return "" }
        return sha256Hex(Data(normalized.utf8))
    }

    /// Evaluates 3-tier duplicate matching: fingerprint -> history contentHash -> directory `.md` scan.
    public static func findMatch(
        fingerprint: String,
        contentHash: String,
        entries: [ClipDedupEntry],
        directoryHashIndex: [String: ClipDedupEntry] = [:],
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> ClipDuplicateMatch? {
        if !fingerprint.isEmpty,
           let hit = entries.first(where: { $0.fingerprint == fingerprint && fileExists($0.fullPath) }) {
            return ClipDuplicateMatch(entry: hit, kind: .fingerprint)
        }
        if !contentHash.isEmpty,
           let hit = entries.first(where: { $0.contentHash == contentHash && fileExists($0.fullPath) }) {
            return ClipDuplicateMatch(entry: hit, kind: .contentHash)
        }
        if !contentHash.isEmpty, let dirHit = directoryHashIndex[contentHash] {
            return ClipDuplicateMatch(entry: dirHit, kind: .directoryScan)
        }
        return nil
    }

    /// Inserts or refreshes a saved clip entry at index 0, bounded to `maxEntries`.
    public static func upsertEntry(
        _ entry: ClipDedupEntry,
        into entries: [ClipDedupEntry],
        maxEntries: Int = maxSavedEntries
    ) -> [ClipDedupEntry] {
        var next = entries.filter { item in
            if !entry.fingerprint.isEmpty && item.fingerprint == entry.fingerprint { return false }
            if !entry.fullPath.isEmpty && item.fullPath == entry.fullPath { return false }
            return true
        }
        next.insert(entry, at: 0)
        if next.count > maxEntries {
            next.removeLast(next.count - maxEntries)
        }
        return next
    }

    private static func normalizeText(_ raw: String) -> String {
        raw.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func normalizeSortedTags(_ raw: String) -> [String] {
        var set = Set<String>()
        for piece in raw.split(whereSeparator: { $0 == "," || $0 == "，" }) {
            let clean = piece.trimmingCharacters(in: .whitespacesAndNewlines)
            if !clean.isEmpty { set.insert(clean) }
        }
        return set.sorted()
    }

    private static func encodeJSONString(_ str: String) -> String {
        if let data = try? JSONEncoder().encode(str), let encoded = String(data: data, encoding: .utf8) {
            return encoded
        }
        return "\"\""
    }

    private static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
