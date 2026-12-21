import Foundation

/// Metadata and cached content for a static cache-friendly AI system prompt prefix.
public struct PromptPrefixEntry: Sendable, Equatable, Codable {
    public let id: String
    public let mode: AIMode
    public let relativePath: String
    public let content: String

    public init(id: String, mode: AIMode, relativePath: String, content: String) {
        self.id = id
        self.mode = mode
        self.relativePath = relativePath
        self.content = content
    }
}

/// Errors emitted when validating or resolving static prompt prefix IDs.
public enum PromptPrefixError: Error, Sendable, Equatable {
    case invalidPrefixID(String)
    case unknownPrefixID(String)
    case emptyPrefixContent(String)
    case modeMismatch(id: String, expected: AIMode, actual: AIMode)
}

/// Thread-safe static prompt prefix validator and in-memory cache.
public final class PromptPrefixRegistry: Sendable {
    public static let captureFastJSONID = "capture-fast-json"
    public static let triageThinkingID = "triage-thinking"
    public static let asrRefineID = "asr-refine"

    public static let defaultRegistry = PromptPrefixRegistry(entries: PromptPrefixRegistry.builtInEntries)

    private let entries: [String: PromptPrefixEntry]
    private let orderedIDs: [String]
    private let lock = NSLock()
    private nonisolated(unsafe) var contentCache: [String: String]

    public init(entries: [PromptPrefixEntry]) {
        var map: [String: PromptPrefixEntry] = [:]
        var ids: [String] = []
        var cache: [String: String] = [:]
        for entry in entries {
            let trimmedID = entry.id.trimmingCharacters(in: .whitespacesAndNewlines)
            if map[trimmedID] == nil {
                ids.append(trimmedID)
            }
            map[trimmedID] = entry
            let trimmedContent = entry.content.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedContent.isEmpty {
                cache[trimmedID] = entry.content
            }
        }
        self.entries = map
        self.orderedIDs = ids
        self.contentCache = cache
    }

    public var registeredIDs: [String] {
        orderedIDs
    }

    public func resolve(id: String, expectedMode: AIMode? = nil) throws -> PromptPrefixEntry {
        let normalized = try validateID(id)
        guard let entry = entries[normalized] else {
            throw PromptPrefixError.unknownPrefixID(normalized)
        }
        let trimmed = entry.content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw PromptPrefixError.emptyPrefixContent(normalized)
        }
        if let expectedMode, entry.mode != expectedMode {
            throw PromptPrefixError.modeMismatch(
                id: normalized,
                expected: expectedMode,
                actual: entry.mode
            )
        }
        lock.lock()
        contentCache[normalized] = entry.content
        lock.unlock()
        return entry
    }

    public func cachedContent(for id: String) throws -> String {
        let normalized = try validateID(id)
        lock.lock()
        let hit = contentCache[normalized]
        lock.unlock()
        if let hit {
            return hit
        }
        return try resolve(id: normalized).content
    }

    private func validateID(_ id: String) throws -> String {
        let normalized = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty,
              normalized.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") })
        else {
            throw PromptPrefixError.invalidPrefixID(id)
        }
        return normalized
    }

    public static let builtInEntries: [PromptPrefixEntry] = [
        PromptPrefixEntry(
            id: captureFastJSONID,
            mode: .fastJSON,
            relativePath: "ais/prompts/capture-fast-json.md",
            content: """
            You are Focal's low-latency task extraction engine for Markdown DSL v1.0.
            Return strictly a single valid JSON object with fields: title, state, priority, tags, due, scheduled, estimatedMinutes, recurrence, customColumns, notes.
            Never invent anchor tokens (^xxxxxx). Preserve identifiers and URLs verbatim.
            """
        ),
        PromptPrefixEntry(
            id: triageThinkingID,
            mode: .thinking,
            relativePath: "ais/prompts/triage-thinking.md",
            content: """
            You are Focal's structured inbox triage engine for Markdown DSL v1.0.
            Analyze inbox items, detect dependencies, propose area/project/section placement, subtasks, riskFlag, and concise rationale as deterministic JSON.
            Never delete or rewrite existing ^xxxxxx anchors.
            """
        ),
        PromptPrefixEntry(
            id: asrRefineID,
            mode: .asrRefine,
            relativePath: "ais/prompts/asr-refine.md",
            content: """
            You are Focal's speech transcript refinement engine for Markdown DSL v1.0.
            Clean spoken transcripts into crisp, faithful task candidates as strict JSON with fields: refinedText, candidateTitle, tags, due, estimatedMinutes, confidence.
            Never hallucinate commitments absent from the transcript.
            """
        ),
    ]
}
