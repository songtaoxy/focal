import Foundation
import FocalCore
import MTableKernel

/// Strategy that resolved a file path inside `FocalPathResolver`.
public enum FocalPathMatchStrategy: String, Sendable, Equatable, Hashable {
    case absolute
    case relative
    case crossMachineSuffixFallback
    case idPrefixSelfHeal
}

/// Result of Focal's four-step path resolution chain.
public enum FocalPathResolutionResult: Sendable, Equatable {
    case resolved(url: URL, matchedBy: FocalPathMatchStrategy, pendingCorrectionPath: String?)
    case icloudDownloading(expectedURL: URL, placeholderURL: URL)
    case missing(expectedURL: URL)
    case rejectedPathEscape(rawPath: String)
    case empty

    public var resolvedURL: URL? {
        if case .resolved(let url, _, _) = self { return url }
        return nil
    }
    public var matchedStrategy: FocalPathMatchStrategy? {
        if case .resolved(_, let strategy, _) = self { return strategy }
        return nil
    }
    public var pendingCorrectionPath: String? {
        if case .resolved(_, _, let pending) = self { return pending }
        return nil
    }
    public var isICloudDownloading: Bool {
        if case .icloudDownloading = self { return true }
        return false
    }
}

/// Thread-safe O(1) in-memory index mapping `uniqueID` (or 6-char Crockford ID) prefixes to file URLs.
public final class FocalIDPrefixIndex: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [String: URL]

    public init(entries: [String: URL] = [:]) {
        self.entries = Dictionary(uniqueKeysWithValues: entries.compactMap { k, v in
            let trimmed = k.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : (trimmed, v.standardizedFileURL)
        })
    }

    public var count: Int { lock.withLock { entries.count } }

    public func register(id: String, url: URL) {
        let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard FocalYAMLRowMapper.isValidTaskID(trimmed) else { return }
        lock.withLock { entries[trimmed] = url.standardizedFileURL }
    }

    public func remove(id: String) {
        lock.withLock { _ = entries.removeValue(forKey: id) }
    }

    public func lookup(id: String) -> URL? {
        let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return lock.withLock { entries[trimmed] }
    }

    /// Scans `vaultRootURL` once to build an in-memory ID-prefix index, skipping hidden and `.mtable` entries.
    public static func build(vaultRootURL: URL, fileManager: FileManager = .default) -> FocalIDPrefixIndex {
        let root = vaultRootURL.standardizedFileURL
        guard let enumerator = fileManager.enumerator(
            at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]
        ) else { return FocalIDPrefixIndex() }
        var map: [String: URL] = [:]
        for case let fileURL as URL in enumerator {
            let name = fileURL.lastPathComponent
            if name == FocalMTableIdentifiers.packageDirectoryName || name == ".git" || name == ".worktrees" {
                enumerator.skipDescendants(); continue
            }
            if (try? fileURL.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true { continue }
            if let extracted = extractLeadingID(from: name) { map[extracted] = fileURL.standardizedFileURL }
        }
        return FocalIDPrefixIndex(entries: map)
    }

    /// Extracts a leading MTable `uniqueID` or 6-char Crockford Base32 ID prefix from a filename.
    public static func extractLeadingID(from fileName: String) -> String? {
        guard !fileName.isEmpty, !(fileName.hasPrefix(".") && fileName.hasSuffix(".icloud")) else { return nil }
        let stem = (fileName as NSString).deletingPathExtension
        guard !stem.isEmpty else { return nil }
        let head = stem.split(maxSplits: 1, omittingEmptySubsequences: false) { $0 == "_" || $0 == " " }.first.map(String.init) ?? stem
        if FocalYAMLRowMapper.isValidTaskID(head) { return head }
        let parts = head.split(separator: "-", omittingEmptySubsequences: false)
        if parts.count >= 3 {
            let candidate3 = parts.prefix(3).joined(separator: "-")
            if EntityAndPathFieldCodec.parseUniqueIDComponents(candidate3) != nil { return candidate3 }
        }
        if let first = parts.first, FocalYAMLRowMapper.isLegacyCrockfordID6(String(first)) { return String(first) }
        return nil
    }
}

/// Four-step path resolver wrapping `MTableKernel.PathResolutionChain` with O(1) ID-prefix self-healing.
public enum FocalPathResolver {
    public static let defaultStandardSubdirectories = PathResolutionChain.defaultStandardSubdirectories

    public static func resolve(
        _ rawPath: String,
        recordID: String? = nil,
        vaultRootURL: URL,
        idIndex: FocalIDPrefixIndex? = nil,
        standardSubdirectories: [String] = defaultStandardSubdirectories,
        homeDirectoryProvider: @Sendable () -> String = SidecarLocationPolicy.realUserHomeDirectory,
        fileManager: FileManager = .default,
        triggerICloudDownload: Bool = true,
        iCloudDownloadHandler: ((URL) -> Void)? = nil
    ) -> FocalPathResolutionResult {
        let stdVault = vaultRootURL.standardizedFileURL
        // Steps 1 & 2 via MTableKernel (defer Step 4 download callback until after Step 3 self-heal).
        let base = PathResolutionChain.resolve(
            rawPath, vaultRootURL: stdVault, standardSubdirectories: standardSubdirectories,
            homeDirectoryProvider: homeDirectoryProvider, fileManager: fileManager,
            triggerICloudDownload: false, iCloudDownloadHandler: nil
        )
        switch base {
        case .empty: return .empty
        case .rejectedPathEscape(let raw): return .rejectedPathEscape(rawPath: raw)
        case .resolved(let url, let strategy):
            let mapped: FocalPathMatchStrategy = switch strategy {
            case .absolute: .absolute
            case .relative: .relative
            case .crossMachineSuffixFallback: .crossMachineSuffixFallback
            }
            let pending = strategy == .crossMachineSuffixFallback ? vaultRelativePath(for: url, vaultRootURL: stdVault, fileManager: fileManager) : nil
            return .resolved(url: url, matchedBy: mapped, pendingCorrectionPath: pending)
        case .icloudDownloading(let expectedURL, let placeholderURL):
            if let healed = attemptIDPrefixHeal(rawPath: rawPath, recordID: recordID, vaultRootURL: stdVault, idIndex: idIndex, fileManager: fileManager) {
                return healed
            }
            if triggerICloudDownload { invokeICloudDownload(placeholderURL, fileManager: fileManager, handler: iCloudDownloadHandler) }
            return .icloudDownloading(expectedURL: expectedURL, placeholderURL: placeholderURL)
        case .missing(let expectedURL):
            if let healed = attemptIDPrefixHeal(rawPath: rawPath, recordID: recordID, vaultRootURL: stdVault, idIndex: idIndex, fileManager: fileManager) {
                return healed
            }
            // Step 4 safety: probe `.icloud` placeholder only; never silently create an empty file.
            if let placeholderURL = PathResolutionChain.iCloudPlaceholderURL(for: expectedURL),
               fileManager.fileExists(atPath: placeholderURL.path) {
                if triggerICloudDownload { invokeICloudDownload(placeholderURL, fileManager: fileManager, handler: iCloudDownloadHandler) }
                return .icloudDownloading(expectedURL: expectedURL, placeholderURL: placeholderURL)
            }
            return .missing(expectedURL: expectedURL)
        }
    }

    private static func attemptIDPrefixHeal(
        rawPath: String, recordID: String?, vaultRootURL: URL, idIndex: FocalIDPrefixIndex?, fileManager: FileManager
    ) -> FocalPathResolutionResult? {
        guard let idIndex else { return nil }
        let candidateID = recordID.flatMap { raw -> String? in
            let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return FocalYAMLRowMapper.isValidTaskID(s) ? s : nil
        } ?? FocalIDPrefixIndex.extractLeadingID(from: URL(fileURLWithPath: rawPath).lastPathComponent)
        guard let id = candidateID, let healedURL = idIndex.lookup(id: id),
              let relative = vaultRelativePath(for: healedURL, vaultRootURL: vaultRootURL, fileManager: fileManager),
              fileManager.fileExists(atPath: healedURL.path) else { return nil }
        return .resolved(url: healedURL.standardizedFileURL, matchedBy: .idPrefixSelfHeal, pendingCorrectionPath: relative)
    }

    private static func invokeICloudDownload(_ placeholderURL: URL, fileManager: FileManager, handler: ((URL) -> Void)?) {
        if let handler { handler(placeholderURL); return }
        #if os(macOS) || os(iOS) || os(tvOS) || os(watchOS)
        try? fileManager.startDownloadingUbiquitousItem(at: placeholderURL)
        #endif
    }

    private static func vaultRelativePath(for targetURL: URL, vaultRootURL: URL, fileManager: FileManager) -> String? {
        let root = canonicalPath(vaultRootURL, fileManager: fileManager)
        let target = canonicalPath(targetURL, fileManager: fileManager)
        let prefix = root.hasSuffix("/") ? root : root + "/"
        guard target.hasPrefix(prefix) else { return nil }
        let relative = String(target.dropFirst(prefix.count))
        return relative.isEmpty ? nil : EntityAndPathFieldCodec.normalizePath(relative)
    }

    private static func canonicalPath(_ url: URL, fileManager: FileManager) -> String {
        var current = url.standardizedFileURL
        var tail: [String] = []
        while !fileManager.fileExists(atPath: current.path) {
            let parent = current.deletingLastPathComponent().standardizedFileURL
            if parent.path == current.path { break }
            tail.append(current.lastPathComponent); current = parent
        }
        var resolved = current.resolvingSymlinksInPath().standardizedFileURL
        for part in tail.reversed() { resolved.appendPathComponent(part) }
        var path = resolved.standardizedFileURL.path
        while path.count > 1 && path.hasSuffix("/") { path.removeLast() }
        return path
    }
}
