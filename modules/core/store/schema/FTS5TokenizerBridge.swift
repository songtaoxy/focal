import Foundation

/// Lightweight CJK + English tokenizer bridge for SQLite FTS5 `unicode61`.
/// Emits ASCII words verbatim and segments CJK runs into unigrams + bigrams so
/// mixed Chinese/English queries match reliably without custom C callbacks.
enum FTS5TokenizerBridge {
    /// Produces space-separated normalized tokens stored inside `task_fts`.
    static func tokenizeForIndex(_ text: String) -> String {
        guard !text.isEmpty else { return "" }
        var outTokens: [String] = []
        var asciiBuf: [UnicodeScalar] = []
        var cjkBuf: [UnicodeScalar] = []

        func flushASCII() {
            guard !asciiBuf.isEmpty else { return }
            outTokens.append(String(String.UnicodeScalarView(asciiBuf)).lowercased())
            asciiBuf.removeAll(keepingCapacity: true)
        }

        func flushCJK() {
            guard !cjkBuf.isEmpty else { return }
            for i in 0..<cjkBuf.count {
                outTokens.append(String(cjkBuf[i]))
                if i + 1 < cjkBuf.count {
                    var pair = String.UnicodeScalarView()
                    pair.append(cjkBuf[i])
                    pair.append(cjkBuf[i + 1])
                    outTokens.append(String(pair))
                }
            }
            cjkBuf.removeAll(keepingCapacity: true)
        }

        for scalar in text.unicodeScalars {
            if isCJKScalar(scalar) {
                flushASCII()
                cjkBuf.append(scalar)
            } else if isWordScalar(scalar) {
                flushCJK()
                asciiBuf.append(scalar)
            } else {
                flushASCII()
                flushCJK()
            }
        }
        flushASCII()
        flushCJK()
        return outTokens.joined(separator: " ")
    }

    /// Compiles raw user input into a safe FTS5 `MATCH` expression (never throws syntax errors).
    static func buildFTS5Query(_ rawQuery: String) -> String {
        let trimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }

        var clauses: [String] = []
        var asciiBuf: [UnicodeScalar] = []
        var cjkBuf: [UnicodeScalar] = []

        func flushASCII() {
            guard !asciiBuf.isEmpty else { return }
            let word = String(String.UnicodeScalarView(asciiBuf)).lowercased()
            asciiBuf.removeAll(keepingCapacity: true)
            let escaped = word.replacingOccurrences(of: "\"", with: "")
            guard !escaped.isEmpty else { return }
            if escaped.count >= 2 {
                clauses.append("\"\(escaped)\"*")
            } else {
                clauses.append("\"\(escaped)\"")
            }
        }

        func flushCJK() {
            guard !cjkBuf.isEmpty else { return }
            if cjkBuf.count == 1 {
                clauses.append("\"\(String(cjkBuf[0]))\"")
            } else {
                for i in 0..<(cjkBuf.count - 1) {
                    var pair = String.UnicodeScalarView()
                    pair.append(cjkBuf[i])
                    pair.append(cjkBuf[i + 1])
                    clauses.append("\"\(String(pair))\"")
                }
            }
            cjkBuf.removeAll(keepingCapacity: true)
        }

        for scalar in trimmed.unicodeScalars {
            if isCJKScalar(scalar) {
                flushASCII()
                cjkBuf.append(scalar)
            } else if isWordScalar(scalar) {
                flushCJK()
                asciiBuf.append(scalar)
            } else {
                flushASCII()
                flushCJK()
            }
        }
        flushASCII()
        flushCJK()
        return clauses.joined(separator: " AND ")
    }

    private static func isCJKScalar(_ s: UnicodeScalar) -> Bool {
        let v = s.value
        return (0x4E00...0x9FFF).contains(v)      // CJK Unified Ideographs
            || (0x3400...0x4DBF).contains(v)      // Extension A
            || (0x20000...0x2A6DF).contains(v)    // Extension B
            || (0xF900...0xFAFF).contains(v)      // Compatibility Ideographs
            || (0x3040...0x30FF).contains(v)      // Hiragana & Katakana
            || (0xAC00...0xD7AF).contains(v)      // Hangul Syllables
    }

    private static func isWordScalar(_ s: UnicodeScalar) -> Bool {
        let v = s.value
        if (0x30...0x39).contains(v) || (0x41...0x5A).contains(v) || (0x61...0x7A).contains(v) {
            return true
        }
        return s == "_"
    }
}
