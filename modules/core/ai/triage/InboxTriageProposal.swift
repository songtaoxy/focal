import Foundation

/// Action proposed by the inbox triage engine for a single task line.
public enum TriageAction: String, Sendable, Equatable, Hashable, Codable, CaseIterable {
    case move, enrich, decompose, keep
    case skipPrivate = "skip_private"
}

/// Line-level diff between the original inbox line and the proposed target line.
public struct TriageDiffLine: Sendable, Equatable, Hashable, Codable {
    public let anchorID: String?
    public let originalLine: String
    public let targetLine: String
    public let propagatesPrivacy: Bool
    public var isChanged: Bool { originalLine != targetLine }

    public init(anchorID: String?, originalLine: String, targetLine: String, propagatesPrivacy: Bool) {
        self.anchorID = anchorID
        self.originalLine = originalLine
        self.targetLine = targetLine
        self.propagatesPrivacy = propagatesPrivacy
    }
}

/// Source inbox item supplied to `TriagePromptRunner` and `TriageProposalDecoder`.
public struct TriageInputItem: Sendable, Equatable, Hashable, Codable {
    public let anchorID: String?
    public let originalLine: String
    public let tags: [String]
    public let isPrivate: Bool

    public init(anchorID: String? = nil, originalLine: String, tags: [String] = [], isPrivate: Bool = false) {
        self.anchorID = anchorID
        self.originalLine = originalLine
        self.tags = tags
        self.isPrivate = isPrivate
    }
}

/// Structured proposal for one triaged inbox item, preserving anchor and privacy markers.
public struct InboxTriageProposal: Sendable, Equatable, Codable {
    public let anchorID: String?
    public let action: TriageAction
    public let suggestedArea: String
    public let suggestedProject: String
    public let suggestedSection: String
    public let priority: String?
    public let subtasks: [String]
    public let tags: [String]
    public let riskFlag: String?
    public let rationale: String
    public let diff: TriageDiffLine
    public var propagatesPrivacy: Bool { diff.propagatesPrivacy }

    public init(
        anchorID: String?, action: TriageAction, suggestedArea: String, suggestedProject: String,
        suggestedSection: String, priority: String? = nil, subtasks: [String] = [],
        tags: [String] = [], riskFlag: String? = nil, rationale: String, diff: TriageDiffLine
    ) {
        self.anchorID = anchorID
        self.action = action
        self.suggestedArea = suggestedArea
        self.suggestedProject = suggestedProject
        self.suggestedSection = suggestedSection
        self.priority = priority
        self.subtasks = subtasks
        self.tags = tags
        self.riskFlag = riskFlag
        self.rationale = rationale
        self.diff = diff
    }
}

/// Report entry recorded when a private item is blocked from leaving the device.
public struct TriageSkippedItem: Sendable, Equatable, Codable {
    public let anchorID: String?
    public let originalLine: String
    public let reason: String
    public let propagatedTags: [String]

    public init(anchorID: String?, originalLine: String, reason: String, propagatedTags: [String]) {
        self.anchorID = anchorID
        self.originalLine = originalLine
        self.reason = reason
        self.propagatedTags = propagatedTags
    }
}

/// Batch output combining validated triage proposals and privacy circuit-breaker skips.
public struct InboxTriageBatch: Sendable, Equatable, Codable {
    public let proposals: [InboxTriageProposal]
    public let circuitBreakerSkipped: [TriageSkippedItem]
    public let model: String?
    public var skippedCount: Int { circuitBreakerSkipped.count }
    public var hasPrivacySkips: Bool { !circuitBreakerSkipped.isEmpty }

    public init(proposals: [InboxTriageProposal], circuitBreakerSkipped: [TriageSkippedItem] = [], model: String? = nil) {
        self.proposals = proposals
        self.circuitBreakerSkipped = circuitBreakerSkipped
        self.model = model
    }
}

/// Strict decoding errors emitted when AI triage JSON violates schema contract.
public enum TriageJSONError: Error, Sendable, Equatable {
    case emptyPayload, invalidUTF8
    case malformedJSON(reason: String)
    case missingField(String)
    case invalidFieldValue(field: String, value: String)
    case unexpectedKeys([String])
}

/// Strict JSON decoder enforcing `ais/prompts/triage-thinking.md` schema, anchor integrity, and privacy propagation.
public enum TriageProposalDecoder {
    private static let allowedRootKeys: Set<String> = ["items"]
    private static let allowedItemKeys: Set<String> = [
        "anchorID", "action", "suggestedArea", "suggestedProject", "suggestedSection",
        "priority", "subtasks", "tags", "riskFlag", "rationale", "originalLine", "targetLine",
    ]
    private static let allowedPriorities: Set<String> = ["p0", "p1", "p2", "p3"]

    public static func decode(_ rawJSON: String, sourceItems: [TriageInputItem] = [], model: String? = nil) throws -> InboxTriageBatch {
        let trimmed = rawJSON.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw TriageJSONError.emptyPayload }
        guard let data = trimmed.data(using: .utf8) else { throw TriageJSONError.invalidUTF8 }
        let parsed: Any
        do { parsed = try JSONSerialization.jsonObject(with: data, options: []) }
        catch { throw TriageJSONError.malformedJSON(reason: "not a valid JSON object") }
        guard let root = parsed as? [String: Any] else { throw TriageJSONError.malformedJSON(reason: "root must be a JSON object") }
        let extraRoot = Set(root.keys).subtracting(allowedRootKeys).sorted()
        guard extraRoot.isEmpty else { throw TriageJSONError.unexpectedKeys(extraRoot) }
        guard let rawItems = root["items"] as? [Any] else {
            throw root["items"] == nil ? TriageJSONError.missingField("items") : TriageJSONError.invalidFieldValue(field: "items", value: "expected array")
        }
        var matched = Set<Int>()
        let proposals = try rawItems.enumerated().map { idx, element -> InboxTriageProposal in
            guard let dict = element as? [String: Any] else { throw TriageJSONError.invalidFieldValue(field: "items[\(idx)]", value: "expected object") }
            return try decodeItem(dict, index: idx, sourceItems: sourceItems, matched: &matched)
        }
        return InboxTriageBatch(proposals: proposals, circuitBreakerSkipped: [], model: model)
    }

    public static func extractPrivacyMarkers(from line: String, tags: [String]) -> [String] {
        let lowerLine = line.lowercased()
        let lowerTags = Set(tags.map { $0.lowercased() })
        return ["#private", "@local"].filter { lowerLine.contains($0) || lowerTags.contains($0) }
    }

    private static func decodeItem(_ dict: [String: Any], index: Int, sourceItems: [TriageInputItem], matched: inout Set<Int>) throws -> InboxTriageProposal {
        let extra = Set(dict.keys).subtracting(allowedItemKeys).sorted()
        guard extra.isEmpty else { throw TriageJSONError.unexpectedKeys(extra) }

        let decodedAnchor = try optionalString(dict, "anchorID").map(normalizeAnchor)
        let area = try requiredString(dict, "suggestedArea")
        let project = try requiredString(dict, "suggestedProject")
        let section = try requiredString(dict, "suggestedSection")
        let rationale = try requiredString(dict, "rationale")
        let riskFlag = try optionalString(dict, "riskFlag")
        let subtasks = try stringArray(dict, "subtasks")
        let decodedTags = try stringArray(dict, "tags")
        let priority = try optionalString(dict, "priority")?.lowercased()
        if let priority, !allowedPriorities.contains(priority) { throw TriageJSONError.invalidFieldValue(field: "priority", value: priority) }

        let action: TriageAction
        if let rawAction = try optionalString(dict, "action") {
            guard let parsed = TriageAction(rawValue: rawAction) else { throw TriageJSONError.invalidFieldValue(field: "action", value: rawAction) }
            action = parsed
        } else {
            action = subtasks.isEmpty ? .move : .decompose
        }

        let source = matchSource(anchorID: decodedAnchor, index: index, in: sourceItems, matched: &matched)
        let anchorID = source?.anchorID.map(normalizeAnchor) ?? decodedAnchor
        let originalLine = try optionalString(dict, "originalLine") ?? source?.originalLine ?? ""
        let explicitTarget = try optionalString(dict, "targetLine")
        let privacyMarkers = extractPrivacyMarkers(from: originalLine, tags: (source?.tags ?? []) + decodedTags)
        let propagatesPrivacy = !privacyMarkers.isEmpty || (source?.isPrivate ?? false)
        let mergedTags = mergeTags(decodedTags + (source?.tags ?? []) + privacyMarkers)
        let targetLine = buildTargetLine(
            explicitTarget: explicitTarget, originalLine: originalLine,
            anchorID: anchorID, priority: priority, tags: mergedTags, requiredMarkers: privacyMarkers
        )
        let diff = TriageDiffLine(anchorID: anchorID, originalLine: originalLine, targetLine: targetLine, propagatesPrivacy: propagatesPrivacy)
        return InboxTriageProposal(
            anchorID: anchorID, action: action, suggestedArea: area, suggestedProject: project,
            suggestedSection: section, priority: priority, subtasks: subtasks, tags: mergedTags,
            riskFlag: riskFlag, rationale: rationale, diff: diff
        )
    }

    private static func requiredString(_ dict: [String: Any], _ key: String) throws -> String {
        guard let raw = dict[key] else { throw TriageJSONError.missingField(key) }
        guard let value = raw as? String else { throw TriageJSONError.invalidFieldValue(field: key, value: "expected string") }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw TriageJSONError.invalidFieldValue(field: key, value: "") }
        return trimmed
    }

    private static func optionalString(_ dict: [String: Any], _ key: String) throws -> String? {
        guard let raw = dict[key], !(raw is NSNull) else { return nil }
        guard let value = raw as? String else { throw TriageJSONError.invalidFieldValue(field: key, value: "expected string or null") }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func stringArray(_ dict: [String: Any], _ key: String) throws -> [String] {
        guard let raw = dict[key], !(raw is NSNull) else { return [] }
        guard let arr = raw as? [Any] else { throw TriageJSONError.invalidFieldValue(field: key, value: "expected string array") }
        return try arr.map { element in
            guard let text = element as? String else { throw TriageJSONError.invalidFieldValue(field: key, value: "array element must be string") }
            return text.trimmingCharacters(in: .whitespacesAndNewlines)
        }.filter { !$0.isEmpty }
    }

    private static func matchSource(anchorID: String?, index: Int, in sources: [TriageInputItem], matched: inout Set<Int>) -> TriageInputItem? {
        if let anchorID, let hit = sources.indices.first(where: { !matched.contains($0) && sources[$0].anchorID.map(normalizeAnchor) == anchorID }) {
            matched.insert(hit)
            return sources[hit]
        }
        guard sources.indices.contains(index), !matched.contains(index) else { return nil }
        matched.insert(index)
        return sources[index]
    }

    private static func normalizeAnchor(_ raw: String) -> String { raw.hasPrefix("^") ? String(raw.dropFirst()) : raw }

    private static func mergeTags(_ tags: [String]) -> [String] {
        var seen = Set<String>()
        return tags.filter { seen.insert($0.lowercased()).inserted }
    }

    private static func buildTargetLine(
        explicitTarget: String?, originalLine: String, anchorID: String?,
        priority: String?, tags: [String], requiredMarkers: [String]
    ) -> String {
        let base = (explicitTarget ?? originalLine).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !base.isEmpty else { return base }
        var body = base
        var anchorToken: String?
        if let anchorID {
            let token = "^\(anchorID)"
            anchorToken = token
            if let range = body.range(of: token) {
                body.removeSubrange(range)
                body = body.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        if explicitTarget == nil {
            if let priority, !body.lowercased().contains("!\(priority)") { body += " !\(priority)" }
            for tag in tags {
                let token = (tag.hasPrefix("#") || tag.hasPrefix("@")) ? tag : "@\(tag)"
                if !body.lowercased().contains(token.lowercased()) { body += " \(token)" }
            }
        }
        for marker in requiredMarkers where !body.lowercased().contains(marker) { body += " \(marker)" }
        if let anchorToken { body += " \(anchorToken)" }
        return body
    }
}
