import Foundation

extension ClipAppAdapters {
    private static let noiseLineTokens: Set<String> = [
        "copy", "copy code", "copied", "copied!", "复制", "复制代码", "已复制",
        "edit", "retry", "regenerate", "share", "thumbs up", "thumbs down",
    ]

    static func preserveCodeLanguageInHtmlHeaders(_ html: String) -> String {
        let headerPattern = #"(?is)<div\b[^>]*class\s*=\s*["'][^"']*(?:code-block-header|code-block-decoration|code-header)[^"']*["'][^>]*>\s*(?:<span\b[^>]*>)?\s*([A-Za-z0-9_+#.-]{1,24})\s*(?:</span>)?[\s\S]{0,120}?</div>\s*<pre\b([^>]*)>\s*<code\b([^>]*)>"#
        guard let regex = try? NSRegularExpression(pattern: headerPattern) else { return html }
        var result = html
        let ns = result as NSString
        for match in regex.matches(in: result, range: NSRange(location: 0, length: ns.length)).reversed() {
            let lang = ns.substring(with: match.range(at: 1)).lowercased()
            let preAttrs = ns.substring(with: match.range(at: 2))
            let codeAttrs = ns.substring(with: match.range(at: 3))
            if knownLanguages.contains(lang) && !codeAttrs.lowercased().contains("language-") {
                let replacement = "<pre\(preAttrs)><code class=\"language-\(lang)\"\(codeAttrs)>"
                result = (result as NSString).replacingCharacters(in: match.range, with: replacement)
            }
        }
        return result
    }

    static func cleanAIChatMarkdown(_ text: String) -> String {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
        var out: [String] = []
        var inFence = false
        var idx = 0

        while idx < lines.count {
            let line = lines[idx]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                if !inFence && trimmed == "```", let prev = out.last {
                    let candidate = prev.trimmingCharacters(in: .whitespaces).lowercased()
                    if knownLanguages.contains(candidate) {
                        out.removeLast()
                        out.append("```\(candidate)")
                        inFence = true
                        idx += 1
                        continue
                    }
                }
                inFence.toggle()
                out.append(line)
                idx += 1
                continue
            }
            if !inFence && noiseLineTokens.contains(trimmed.lowercased()) {
                idx += 1
                continue
            }
            out.append(line)
            idx += 1
        }
        return out.joined(separator: "\n")
            .replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func cleanAIChatPlainText(_ text: String) -> String {
        let lines = text.components(separatedBy: "\n")
        let filtered = lines.filter { !noiseLineTokens.contains($0.trimmingCharacters(in: .whitespaces).lowercased()) }
        return filtered.joined(separator: "\n")
            .replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func normalizePlainText(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\u{00A0}", with: " ")
            .trimmingCharacters(in: .newlines)
    }

    static func dedentCommonWhitespace(_ text: String) -> String {
        let lines = text.components(separatedBy: "\n")
        let nonEmpty = lines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard !nonEmpty.isEmpty else { return text.trimmingCharacters(in: .whitespacesAndNewlines) }
        let minIndent = nonEmpty.map { line -> Int in
            line.prefix(while: { $0 == " " || $0 == "\t" }).count
        }.min() ?? 0
        guard minIndent > 0 else { return trimTrailingSpacesPerLine(text) }
        let dedented = lines.map { line -> String in
            line.count >= minIndent ? String(line.dropFirst(minIndent)) : line
        }.joined(separator: "\n")
        return trimTrailingSpacesPerLine(dedented)
    }

    static func trimTrailingSpacesPerLine(_ text: String) -> String {
        text.components(separatedBy: "\n")
            .map { $0.replacingOccurrences(of: #"[ \t]+$"#, with: "", options: .regularExpression) }
            .joined(separator: "\n")
            .trimmingCharacters(in: .newlines)
    }

    static func inferTerminalLanguage(fromWindowTitle windowTitle: String) -> String? {
        let lower = windowTitle.lowercased()
        if lower.contains("zsh") { return "zsh" }
        if lower.contains("fish") { return "fish" }
        if lower.contains("python") { return "python" }
        if lower.contains("node") { return "javascript" }
        if lower.contains("bash") || lower.contains("sh") { return "bash" }
        return "bash"
    }

    static func formatEditorMarkdown(
        markdownFromHtml: String,
        plainCode: String,
        language: String?,
        windowTitle: String,
        selectionType: ClipSelectionType
    ) -> String {
        let lowerTitle = windowTitle.lowercased()
        if lowerTitle.contains(".md") || lowerTitle.contains(".markdown") || lowerTitle.contains(".txt") {
            return markdownFromHtml.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let trimmed = plainCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if selectionType == .word && !trimmed.contains("\n") {
            return "`\(trimmed)`"
        }
        let fence = trimmed.contains("```") ? "````" : "```"
        let lang = language ?? ""
        return "\(fence)\(lang)\n\(plainCode)\n\(fence)"
    }

    static func formatTerminalMarkdown(
        plainText: String,
        language: String,
        selectionType: ClipSelectionType
    ) -> String {
        let trimmed = plainText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if selectionType == .word && !trimmed.contains("\n") {
            return "`\(trimmed)`"
        }
        let fence = trimmed.contains("```") ? "````" : "```"
        return "\(fence)\(language)\n\(plainText)\n\(fence)"
    }
}
