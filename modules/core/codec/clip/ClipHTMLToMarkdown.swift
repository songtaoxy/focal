import Foundation

/// Zero-dependency pure Swift HTML-to-Markdown converter for rich iOS/macOS clipboard payloads (`public.html`).
public enum ClipHTMLToMarkdown: Sendable {
    private static let skipTags: Set<String> = ["SCRIPT", "STYLE", "NOSCRIPT", "TEMPLATE", "BUTTON"]
    private static let voidTags: Set<String> = [
        "AREA", "BASE", "BR", "COL", "EMBED", "HR", "IMG", "INPUT",
        "LINK", "META", "PARAM", "SOURCE", "TRACK", "WBR",
    ]
    private static let blockTags: Set<String> = [
        "P", "DIV", "SECTION", "ARTICLE", "HEADER", "FOOTER", "MAIN",
        "ASIDE", "NAV", "FIGURE", "FIGCAPTION", "DETAILS", "SUMMARY",
    ]

    private enum Node {
        case text(String)
        case element(tag: String, attrs: [String: String], children: [Node])
    }

    /// Converts an HTML fragment string into clean, normalized Markdown.
    public static func convert(_ html: String) -> String {
        let trimmed = html.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let rootChildren = parseMiniDOM(trimmed)
        let raw = renderNodes(rootChildren, listDepth: 0)
        return normalizeOutput(raw)
    }

    private static func parseMiniDOM(_ html: String) -> [Node] {
        struct Frame {
            let tag: String
            let attrs: [String: String]
            var children: [Node]
        }
        var stack: [Frame] = [Frame(tag: "BODY", attrs: [:], children: [])]
        let cleaned = html.replacingOccurrences(of: #"<!--[\s\S]*?-->"#, with: "", options: .regularExpression)
        var idx = cleaned.startIndex

        while idx < cleaned.endIndex {
            if cleaned[idx] == "<", let closeAngle = cleaned[idx...].firstIndex(of: ">") {
                let rawTag = String(cleaned[cleaned.index(after: idx)..<closeAngle])
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                idx = cleaned.index(after: closeAngle)
                if rawTag.isEmpty || rawTag.hasPrefix("!") || rawTag.hasPrefix("?") { continue }

                if rawTag.hasPrefix("/") {
                    let closing = rawTag.dropFirst().trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                    if let matchIdx = stack.indices.dropFirst().reversed().first(where: { stack[$0].tag == closing }) {
                        while stack.count > matchIdx {
                            let finished = stack.removeLast()
                            stack[stack.count - 1].children.append(
                                .element(tag: finished.tag, attrs: finished.attrs, children: finished.children)
                            )
                        }
                    }
                    continue
                }

                let selfClosing = rawTag.hasSuffix("/")
                let body = selfClosing ? String(rawTag.dropLast()) : rawTag
                let (tagName, attrs) = parseTagHeader(body)
                guard !tagName.isEmpty else { continue }
                if selfClosing || voidTags.contains(tagName) {
                    stack[stack.count - 1].children.append(.element(tag: tagName, attrs: attrs, children: []))
                } else {
                    stack.append(Frame(tag: tagName, attrs: attrs, children: []))
                }
            } else {
                let nextAngle = cleaned[idx...].firstIndex(of: "<") ?? cleaned.endIndex
                let text = decodeEntities(String(cleaned[idx..<nextAngle]))
                if !text.isEmpty {
                    stack[stack.count - 1].children.append(.text(text))
                }
                idx = nextAngle
            }
        }

        while stack.count > 1 {
            let finished = stack.removeLast()
            stack[stack.count - 1].children.append(
                .element(tag: finished.tag, attrs: finished.attrs, children: finished.children)
            )
        }
        return stack[0].children
    }

    private static func parseTagHeader(_ raw: String) -> (String, [String: String]) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let firstSpace = trimmed.firstIndex(where: { $0.isWhitespace }) else {
            return (trimmed.uppercased(), [:])
        }
        let name = String(trimmed[..<firstSpace]).uppercased()
        let attrPart = String(trimmed[firstSpace...])
        var attrs: [String: String] = [:]
        let pattern = #"([a-zA-Z0-9_:-]+)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'=<>`]+)))?"#
        if let regex = try? NSRegularExpression(pattern: pattern) {
            let ns = attrPart as NSString
            for m in regex.matches(in: attrPart, range: NSRange(location: 0, length: ns.length)) {
                let key = ns.substring(with: m.range(at: 1)).lowercased()
                let r2 = m.range(at: 2), r3 = m.range(at: 3), r4 = m.range(at: 4)
                let valRange = r2.location != NSNotFound ? r2 : (r3.location != NSNotFound ? r3 : r4)
                let val = valRange.location != NSNotFound ? decodeEntities(ns.substring(with: valRange)) : ""
                attrs[key] = val
            }
        }
        return (name, attrs)
    }

    private static func renderNodes(_ nodes: [Node], listDepth: Int) -> String {
        nodes.map { renderNode($0, listDepth: listDepth) }.joined()
    }

    private static func renderNode(_ node: Node, listDepth: Int) -> String {
        switch node {
        case .text(let raw):
            return raw.replacingOccurrences(of: #"[ \t\r\n]+"#, with: " ", options: .regularExpression)
        case .element(let tag, let attrs, let children):
            if skipTags.contains(tag) || attrs["aria-hidden"] == "true" { return "" }
            switch tag {
            case "BR": return "\n"
            case "HR": return "\n\n---\n\n"
            case "H1", "H2", "H3", "H4", "H5", "H6":
                let level = Int(String(tag.dropFirst())) ?? 1
                let inner = renderNodes(children, listDepth: listDepth).trimmingCharacters(in: .whitespacesAndNewlines)
                return inner.isEmpty ? "" : "\n\n\(String(repeating: "#", count: level)) \(inner)\n\n"
            case "STRONG", "B":
                return wrapInline("**", renderNodes(children, listDepth: listDepth))
            case "EM", "I":
                return wrapInline("*", renderNodes(children, listDepth: listDepth))
            case "DEL", "S":
                return wrapInline("~~", renderNodes(children, listDepth: listDepth))
            case "CODE":
                let code = collectPlainText(children).replacingOccurrences(of: "\n", with: " ")
                return code.isEmpty ? "" : "`\(code)`"
            case "PRE":
                let (lang, code) = extractPreCode(attrs: attrs, children: children)
                let clean = code.trimmingCharacters(in: CharacterSet.newlines)
                return clean.isEmpty ? "" : "\n\n```\(lang)\n\(clean)\n```\n\n"
            case "A":
                let href = (attrs["href"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let label = renderNodes(children, listDepth: listDepth).trimmingCharacters(in: .whitespacesAndNewlines)
                if href.isEmpty || href.hasPrefix("#") || href.lowercased().hasPrefix("javascript:") {
                    return label
                }
                return "[\(label.isEmpty ? href : label)](\(href))"
            case "IMG":
                let src = (attrs["src"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !src.isEmpty, !src.lowercased().hasPrefix("data:") else { return "" }
                let alt = (attrs["alt"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                return "![\(alt)](\(src))"
            case "BLOCKQUOTE":
                let inner = normalizeOutput(renderNodes(children, listDepth: listDepth))
                guard !inner.isEmpty else { return "" }
                let quoted = inner.split(separator: "\n", omittingEmptySubsequences: false)
                    .map { $0.trimmingCharacters(in: .whitespaces).isEmpty ? ">" : "> \($0)" }
                    .joined(separator: "\n")
                return "\n\n\(quoted)\n\n"
            case "UL", "OL":
                return renderList(children: children, ordered: tag == "OL", depth: listDepth)
            default:
                let inner = renderNodes(children, listDepth: listDepth)
                guard !inner.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return "" }
                return blockTags.contains(tag) ? "\n\n\(inner.trimmingCharacters(in: .whitespacesAndNewlines))\n\n" : inner
            }
        }
    }

    private static func renderList(children: [Node], ordered: Bool, depth: Int) -> String {
        let indent = String(repeating: "  ", count: depth)
        var lines: [String] = []
        var idx = 1
        for child in children {
            if case .element(let tag, _, let liChildren) = child, tag == "LI" {
                let body = renderNodes(liChildren, listDepth: depth + 1)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !body.isEmpty {
                    let prefix = ordered ? "\(idx). " : "- "
                    lines.append("\(indent)\(prefix)\(body)")
                    idx += 1
                }
            }
        }
        guard !lines.isEmpty else { return "" }
        let block = lines.joined(separator: "\n")
        return depth == 0 ? "\n\n\(block)\n\n" : "\n\(block)"
    }

    private static func extractPreCode(attrs: [String: String], children: [Node]) -> (String, String) {
        for child in children {
            if case .element(let tag, let cAttrs, let cChildren) = child, tag == "CODE" {
                let lang = detectLang(cAttrs) ?? detectLang(attrs) ?? ""
                return (lang, collectPlainText(cChildren))
            }
        }
        return (detectLang(attrs) ?? "", collectPlainText(children))
    }

    private static func detectLang(_ attrs: [String: String]) -> String? {
        for key in ["data-language", "data-lang", "class"] {
            guard let raw = attrs[key], !raw.isEmpty else { continue }
            if let range = raw.range(of: #"(?:language-|lang-)([a-zA-Z0-9_+#.-]+)"#, options: .regularExpression) {
                let token = String(raw[range])
                return token.replacingOccurrences(of: "language-", with: "")
                    .replacingOccurrences(of: "lang-", with: "")
                    .lowercased()
            }
        }
        return nil
    }

    private static func collectPlainText(_ nodes: [Node]) -> String {
        nodes.map { node in
            switch node {
            case .text(let s): return s
            case .element(let tag, _, let c):
                if tag == "BR" { return "\n" }
                if skipTags.contains(tag) { return "" }
                return collectPlainText(c)
            }
        }.joined()
    }

    private static func wrapInline(_ marker: String, _ inner: String) -> String {
        let core = inner.trimmingCharacters(in: .whitespacesAndNewlines)
        return core.isEmpty ? inner : "\(marker)\(core)\(marker)"
    }

    private static func decodeEntities(_ str: String) -> String {
        str.replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&mdash;", with: "—")
            .replacingOccurrences(of: "&ndash;", with: "–")
            .replacingOccurrences(of: "&hellip;", with: "…")
            .replacingOccurrences(of: "&amp;", with: "&")
    }

    public static func normalizeOutput(_ raw: String) -> String {
        raw.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: #"[ \t]+\n"#, with: "\n", options: .regularExpression)
            .replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
