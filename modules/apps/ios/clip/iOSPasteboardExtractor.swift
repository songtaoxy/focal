#if os(iOS)
import FocalCore
import Foundation
import UIKit
import UniformTypeIdentifiers

/// Immutable snapshot of rich + plain clipboard content extracted off `@MainActor`.
struct iOSClipboardSnapshot: Sendable, Equatable {
    let changeCount: Int
    let markdownExcerpt: String
    let plainTextExcerpt: String
    let detectedURL: String
    let detectedSite: String
    let capturedAt: Date

    var isEmpty: Bool {
        markdownExcerpt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && plainTextExcerpt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

/// Reads `UIPasteboard.general` payloads off the main thread and normalizes HTML/URL/Text into Markdown.
enum iOSPasteboardExtractor: Sendable {
    static func extractCurrent() async -> iOSClipboardSnapshot {
        await Task.detached(priority: .userInitiated) {
            extractSynchronously()
        }.value
    }

    private static func extractSynchronously() -> iOSClipboardSnapshot {
        let board = UIPasteboard.general
        let count = board.changeCount
        let items = board.items

        var rawHTML: String?
        var rawPlain: String?
        var rawURLString: String?

        let htmlTypes = [UTType.html.identifier, "public.html", "Apple HTML pasteboard type"]
        let textTypes = [UTType.utf8PlainText.identifier, UTType.plainText.identifier, "public.text"]
        let urlTypes = [UTType.url.identifier, "public.url"]

        for item in items {
            if rawHTML == nil {
                for key in htmlTypes {
                    if let val = decodeString(item[key]), !val.isEmpty {
                        rawHTML = val
                        break
                    }
                }
            }
            if rawPlain == nil {
                for key in textTypes {
                    if let val = decodeString(item[key]), !val.isEmpty {
                        rawPlain = val
                        break
                    }
                }
            }
            if rawURLString == nil {
                for key in urlTypes {
                    if let url = item[key] as? URL {
                        rawURLString = url.absoluteString
                        break
                    } else if let str = decodeString(item[key]), isWebScheme(str) {
                        rawURLString = str
                        break
                    }
                }
            }
        }

        if rawPlain == nil {
            rawPlain = board.string
        }
        if rawURLString == nil, let url = board.url {
            rawURLString = url.absoluteString
        }

        let plain = (rawPlain ?? rawURLString ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let htmlConverted = rawHTML.map { ClipHTMLToMarkdown.convert($0) } ?? ""
        let markdown = htmlConverted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? plain : htmlConverted

        let resolvedURL = rawURLString ?? detectFirstWebURL(in: plain) ?? ""
        let site = inferSiteName(from: resolvedURL)

        return iOSClipboardSnapshot(
            changeCount: count,
            markdownExcerpt: markdown,
            plainTextExcerpt: plain.isEmpty ? markdown : plain,
            detectedURL: resolvedURL,
            detectedSite: site,
            capturedAt: Date()
        )
    }

    private static func isWebScheme(_ candidate: String) -> Bool {
        guard let scheme = URL(string: candidate)?.scheme?.lowercased() else { return false }
        return scheme == "http" || scheme == "https"
    }

    private static func decodeString(_ raw: Any?) -> String? {
        if let s = raw as? String { return s }
        if let d = raw as? Data {
            return String(data: d, encoding: .utf8) ?? String(data: d, encoding: .unicode)
        }
        return nil
    }

    private static func detectFirstWebURL(in text: String) -> String? {
        guard !text.isEmpty,
              let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else {
            return nil
        }
        let ns = text as NSString
        let matches = detector.matches(in: text, range: NSRange(location: 0, length: ns.length))
        for match in matches {
            if let url = match.url, let scheme = url.scheme?.lowercased(),
               scheme == "http" || scheme == "https" {
                return url.absoluteString
            }
        }
        return nil
    }

    static func inferSiteName(from urlString: String) -> String {
        guard !urlString.isEmpty,
              let host = URLComponents(string: urlString)?.host?.lowercased(),
              !host.isEmpty else {
            return "ios"
        }
        let stripped = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        let parts = stripped.split(separator: ".")
        if parts.count >= 2, let core = parts.dropLast().last {
            let token = String(core)
            if token != "com" && token != "co" && token != "org" && token != "net" {
                return ClipMarkdownBuilder.sanitizeSlug(token, maxLength: 20)
            }
        }
        return ClipMarkdownBuilder.sanitizeSlug(stripped, maxLength: 20)
    }
}
#endif
