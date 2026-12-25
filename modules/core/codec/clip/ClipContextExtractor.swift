import Foundation

/// Pure Swift 6 text granularity classifier and sentence context extractor
/// aligned with `desktop-clip-md` and `web-clip-md` semantics.
public enum ClipContextExtractor: Sendable {
    public static func classifySelection(_ text: String) -> ClipSelectionType {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed.contains("\n") || trimmed.contains("\r") {
            return .paragraph
        }

        let delimiterChars = CharacterSet(charactersIn: "。！？；!?;.")
        let hasSentencePunctuation = trimmed.unicodeScalars.contains { delimiterChars.contains($0) }
        let words = trimmed.split(whereSeparator: { $0.isWhitespace })
        if words.count <= 1 && trimmed.count <= 24 && !hasSentencePunctuation {
            return .word
        }
        if words.count <= 2 && trimmed.count <= 20 && !hasSentencePunctuation {
            return .word
        }

        var sentenceBreaks = 0
        let chars = Array(trimmed)
        for index in chars.indices where isSentenceDelimiter(chars, at: index) {
            sentenceBreaks += 1
        }
        return (sentenceBreaks <= 1 && trimmed.count <= 220) ? .sentence : .paragraph
    }

    public static func isSentenceDelimiter(_ chars: [Character], at index: Int) -> Bool {
        let ch = chars[index]
        if ch == "\n" || ch == "。" || ch == "！" || ch == "？" || ch == "；" || ch == "!" || ch == "?" {
            return true
        }
        if ch == "." || ch == ";" {
            let prev: Character = index > 0 ? chars[index - 1] : "\0"
            let next: Character = index + 1 < chars.count ? chars[index + 1] : "\0"
            if prev.isNumber && next.isNumber { return false }
            if ch == "." && prev.isASCII && prev.isLetter && next.isASCII && next.isLetter { return false }
            return true
        }
        return false
    }

    public static func extractSentenceContext(
        fullText: String,
        selectedText: String,
        selectedRangeLocation: Int? = nil
    ) -> String {
        let trimmedSelection = selectedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !fullText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !trimmedSelection.isEmpty else {
            return ""
        }

        let chars = Array(fullText)
        let selChars = Array(selectedText)
        let startOffset: Int?
        if let loc = selectedRangeLocation, loc >= 0, loc <= chars.count {
            startOffset = loc
        } else if let range = fullText.range(of: selectedText) ?? fullText.range(of: trimmedSelection) {
            startOffset = fullText.distance(from: fullText.startIndex, to: range.lowerBound)
        } else {
            startOffset = nil
        }

        guard let start = startOffset, start >= 0, start < chars.count else { return "" }
        let endOffset = min(chars.count, start + selChars.count)

        var sentStart = 0
        if start > 0 {
            for idx in stride(from: start - 1, through: 0, by: -1) where isSentenceDelimiter(chars, at: idx) {
                sentStart = idx + 1
                break
            }
        }

        var sentEnd = chars.count
        if endOffset < chars.count {
            for idx in endOffset..<chars.count where isSentenceDelimiter(chars, at: idx) {
                sentEnd = chars[idx] == "\n" ? idx : idx + 1
                break
            }
        }

        guard sentStart < sentEnd else { return "" }
        let rawSentence = String(chars[sentStart..<sentEnd])
        let collapsed = rawSentence
            .replacingOccurrences(of: #"[ \t\r\n]+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if collapsed.isEmpty || collapsed == trimmedSelection { return "" }
        return collapsed.count > 500 ? String(collapsed.prefix(500)) + "…" : collapsed
    }
}
