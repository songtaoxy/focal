import Foundation
import MTableKernel

extension FocalYAMLRowMapper {
    // MARK: - Normalization Helpers

    static func normalizeToCell(_ raw: String, for columnID: ColumnID) -> String? {
        guard let trimmed = nonEmpty(raw) else { return nil }
        switch columnID {
        case FocalMTableColumns.progress:
            guard let num = Int(trimmed) else { return trimmed }
            return String(max(0, min(100, num)))
        case FocalMTableColumns.estMin, FocalMTableColumns.actMin, FocalMTableColumns.remMin:
            guard let num = Int(trimmed) else { return trimmed }
            return String(max(0, num))
        case let id where listColumns.contains(id):
            let tokens = parseListTokens(trimmed)
            return tokens.isEmpty ? nil : tokens.joined(separator: ", ")
        case FocalMTableColumns.weight:
            guard let num = Double(trimmed), num.isFinite else { return trimmed }
            if num == num.rounded(), abs(num) < 1e12 {
                return String(Int64(num))
            }
            return String(num)
        case FocalMTableColumns.isPrivate:
            return parseBoolString(trimmed) ? "true" : "false"
        case FocalMTableColumns.artifactPath:
            return trimmed.hasPrefix("{") ? trimmed : EntityAndPathFieldCodec.normalizePath(trimmed)
        default:
            return trimmed
        }
    }

    static func normalizeToYAML(
        _ raw: String?,
        for columnID: ColumnID,
        contactRows: [(id: RowID, rawCells: [ColumnID: String?])]? = nil
    ) -> String? {
        guard let trimmed = nonEmpty(raw) else { return nil }
        switch columnID {
        case FocalMTableColumns.isPrivate:
            return parseBoolString(trimmed) ? "true" : "false"
        case FocalMTableColumns.progress:
            guard let num = Int(trimmed) else { return trimmed }
            return String(max(0, min(100, num)))
        case FocalMTableColumns.estMin, FocalMTableColumns.actMin, FocalMTableColumns.remMin:
            guard let num = Int(trimmed) else { return trimmed }
            return String(max(0, num))
        case let id where FocalMTableColumns.peopleSingleColumns.contains(id):
            if let contactRows, !contactRows.isEmpty,
               let matched = FocalContactReferenceCodec.matchContactRow(for: trimmed, in: contactRows) {
                return nonEmpty(FocalContactReferenceCodec.contactDisplayName(for: matched))
            }
            return nonEmpty(FocalContactReferenceCodec.displayName(from: trimmed))
        case let id where listColumns.contains(id):
            let tokens = parseListTokens(trimmed)
            return tokens.isEmpty ? nil : "[\(tokens.joined(separator: ", "))]"
        default:
            return trimmed
        }
    }

    static func resolveKind(taskFlag: String?, clipFlag: String?) -> String? {
        let isTask = isFlagY(taskFlag)
        let isClip = isFlagY(clipFlag)
        if isTask && isClip { return "task+clip" }
        if isClip { return "clip" }
        if isTask { return "task" }
        return nil
    }

    private static func isFlagY(_ value: String?) -> Bool {
        value?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "y"
    }

    private static func parseBoolString(_ value: String) -> Bool {
        let lower = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return lower == "true" || lower == "yes" || lower == "1"
    }

    private static func parseListTokens(_ raw: String) -> [String] {
        var body = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if body.hasPrefix("[") && body.hasSuffix("]") && body.count >= 2 {
            body = String(body.dropFirst().dropLast())
        }
        var seen = Set<String>()
        var tokens: [String] = []
        for part in body.split(separator: ",") {
            var token = part.trimmingCharacters(in: .whitespacesAndNewlines)
            if token.count >= 2,
               ((token.hasPrefix("\"") && token.hasSuffix("\"")) || (token.hasPrefix("'") && token.hasSuffix("'"))) {
                token = String(token.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard !token.isEmpty, seen.insert(token).inserted else { continue }
            tokens.append(token)
        }
        return tokens
    }

    static func nonEmpty(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return (trimmed.isEmpty || trimmed == "null" || trimmed == "~") ? nil : trimmed
    }
}
