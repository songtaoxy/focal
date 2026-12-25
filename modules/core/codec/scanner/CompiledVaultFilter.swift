import Foundation

/// Live syntax validation result for a single regex pattern.
public struct RegexValidationResult: Sendable, Equatable, Hashable {
    public let pattern: String
    public let isValid: Bool
    public let errorMessage: String?

    public init(pattern: String, isValid: Bool, errorMessage: String? = nil) {
        self.pattern = pattern
        self.isValid = isValid
        self.errorMessage = errorMessage
    }
}

/// Reason why a directory or file path was excluded by `CompiledVaultFilter`.
public enum VaultFilterMatchReason: Sendable, Equatable, Hashable {
    case hiddenItem(component: String)
    case ignoredDirectory(rule: String)
    case ignoredFile(rule: String)
    case directoryRegex(pattern: String)
    case fileRegex(pattern: String)

    public var description: String {
        switch self {
        case .hiddenItem(let component):
            return "隐藏项: \(component)"
        case .ignoredDirectory(let rule):
            return "忽略目录: \(rule)"
        case .ignoredFile(let rule):
            return "忽略文件: \(rule)"
        case .directoryRegex(let pattern):
            return "目录正则: \(pattern)"
        case .fileRegex(let pattern):
            return "文件正则: \(pattern)"
        }
    }
}

/// Result of evaluating a sample relative path against the compiled filter rules.
public struct VaultFilterPreviewResult: Sendable, Equatable, Hashable {
    public let path: String
    public let isDirectory: Bool
    public let isExcluded: Bool
    public let reason: VaultFilterMatchReason?

    public var reasonDescription: String {
        reason?.description ?? "已放行"
    }
}

/// Immutable compiled representation of `VaultFilterConfig` for fast pruning and live preview.
public struct CompiledVaultFilter: @unchecked Sendable {
    public struct CompiledRegex: @unchecked Sendable {
        public let pattern: String
        fileprivate let regex: NSRegularExpression
    }

    public let config: VaultFilterConfig
    public let signature: String
    public let skipHiddenItems: Bool
    public let ignoredDirectories: Set<String>
    public let ignoredFiles: Set<String>
    public let directoryRegexes: [CompiledRegex]
    public let fileRegexes: [CompiledRegex]
    public let invalidDirectoryPatterns: [RegexValidationResult]
    public let invalidFilePatterns: [RegexValidationResult]

    private let ignoredDirectoryNames: Set<String>
    private let ignoredDirectoryPaths: [String]
    private let ignoredFileNames: Set<String>
    private let ignoredFilePaths: Set<String>

    public init(config: VaultFilterConfig) {
        let norm = config.normalized()
        self.config = norm
        self.signature = norm.signature
        self.skipHiddenItems = norm.skipHiddenItems
        self.ignoredDirectories = Set(norm.ignoredDirectories)
        self.ignoredFiles = Set(norm.ignoredFiles)

        var dirNames = Set<String>()
        var dirPaths: [String] = []
        for rule in norm.ignoredDirectories {
            if rule.contains("/") { dirPaths.append(rule) } else { dirNames.insert(rule) }
        }
        self.ignoredDirectoryNames = dirNames
        self.ignoredDirectoryPaths = dirPaths

        var fileNames = Set<String>()
        var filePaths = Set<String>()
        for rule in norm.ignoredFiles {
            if rule.contains("/") { filePaths.insert(rule) } else { fileNames.insert(rule) }
        }
        self.ignoredFileNames = fileNames
        self.ignoredFilePaths = filePaths

        let (compiledDirs, invalidDirs) = Self.compilePatterns(norm.directoryRegexPatterns)
        let (compiledFiles, invalidFiles) = Self.compilePatterns(norm.fileRegexPatterns)
        self.directoryRegexes = compiledDirs
        self.invalidDirectoryPatterns = invalidDirs
        self.fileRegexes = compiledFiles
        self.invalidFilePatterns = invalidFiles
    }

    public init(vaultConfig: VaultFilterConfig, globalConfig: VaultFilterConfig = .defaultGlobal) {
        self.init(config: vaultConfig.resolved(against: globalConfig))
    }

    /// Validates a single regex pattern in real time using `NSRegularExpression`.
    public static func validateRegex(_ pattern: String) -> RegexValidationResult {
        let trimmed = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return RegexValidationResult(pattern: trimmed, isValid: false, errorMessage: "正则表达式不能为空")
        }
        do {
            _ = try NSRegularExpression(pattern: trimmed, options: [])
            return RegexValidationResult(pattern: trimmed, isValid: true)
        } catch {
            return RegexValidationResult(pattern: trimmed, isValid: false, errorMessage: error.localizedDescription)
        }
    }

    /// Returns `true` if a directory subtree should be pruned during scanning.
    public func shouldSkipDirectory(relativePath: String, name: String? = nil) -> Bool {
        skipReasonForDirectory(relativePath: relativePath, name: name) != nil
    }

    /// Returns the first matching exclusion reason for a directory, or `nil` if allowed.
    public func skipReasonForDirectory(relativePath: String, name: String? = nil) -> VaultFilterMatchReason? {
        let normalized = Self.normalizePath(relativePath)
        let components = normalized.split(separator: "/").map(String.init)
        let dirName = name?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmptyOrNil ?? components.last ?? ""
        return matchDirectory(normalizedPath: normalized, components: components, directoryName: dirName)
    }

    /// Returns `true` if a file path (or any of its parent directories) should be excluded.
    public func shouldSkipFile(relativePath: String, name: String? = nil) -> Bool {
        skipReasonForFile(relativePath: relativePath, name: name) != nil
    }

    /// Returns the first matching exclusion reason for a file, or `nil` if allowed.
    public func skipReasonForFile(relativePath: String, name: String? = nil) -> VaultFilterMatchReason? {
        let normalized = Self.normalizePath(relativePath)
        let components = normalized.split(separator: "/").map(String.init)
        let fileName = name?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmptyOrNil ?? components.last ?? ""

        if components.count > 1 {
            let parentComponents = Array(components.dropLast())
            let parentPath = parentComponents.joined(separator: "/")
            if let dirReason = matchDirectory(
                normalizedPath: parentPath,
                components: parentComponents,
                directoryName: parentComponents.last ?? ""
            ) {
                return dirReason
            }
        }

        if skipHiddenItems, !fileName.isEmpty, Self.isHiddenComponent(fileName) {
            return .hiddenItem(component: fileName)
        }
        if !fileName.isEmpty, ignoredFileNames.contains(fileName) {
            return .ignoredFile(rule: fileName)
        }
        if !normalized.isEmpty, ignoredFilePaths.contains(normalized) {
            return .ignoredFile(rule: normalized)
        }
        if let pattern = firstRegexMatch(in: fileRegexes, fullPath: normalized, leafName: fileName) {
            return .fileRegex(pattern: pattern)
        }
        return nil
    }

    /// Evaluates a sample path for live UI rule preview and reports the exact hit reason.
    public func evaluatePreviewPath(_ rawPath: String, isDirectory: Bool) -> VaultFilterPreviewResult {
        let normalized = Self.normalizePath(rawPath)
        let reason = isDirectory
            ? skipReasonForDirectory(relativePath: normalized)
            : skipReasonForFile(relativePath: normalized)
        return VaultFilterPreviewResult(
            path: normalized,
            isDirectory: isDirectory,
            isExcluded: reason != nil,
            reason: reason
        )
    }

    private func matchDirectory(
        normalizedPath: String,
        components: [String],
        directoryName: String
    ) -> VaultFilterMatchReason? {
        if skipHiddenItems {
            for component in components where Self.isHiddenComponent(component) {
                return .hiddenItem(component: component)
            }
            if components.isEmpty, Self.isHiddenComponent(directoryName) {
                return .hiddenItem(component: directoryName)
            }
        }
        for component in components where ignoredDirectoryNames.contains(component) {
            return .ignoredDirectory(rule: component)
        }
        if components.isEmpty, ignoredDirectoryNames.contains(directoryName) {
            return .ignoredDirectory(rule: directoryName)
        }
        if !normalizedPath.isEmpty {
            for rule in ignoredDirectoryPaths {
                if normalizedPath == rule || normalizedPath.hasPrefix(rule + "/") {
                    return .ignoredDirectory(rule: rule)
                }
            }
        }
        if !directoryRegexes.isEmpty {
            for entry in directoryRegexes {
                if matches(entry.regex, target: normalizedPath) {
                    return .directoryRegex(pattern: entry.pattern)
                }
                for component in components where matches(entry.regex, target: component) {
                    return .directoryRegex(pattern: entry.pattern)
                }
                if components.isEmpty, !directoryName.isEmpty, matches(entry.regex, target: directoryName) {
                    return .directoryRegex(pattern: entry.pattern)
                }
            }
        }
        return nil
    }

    private func firstRegexMatch(in entries: [CompiledRegex], fullPath: String, leafName: String) -> String? {
        for entry in entries {
            if !fullPath.isEmpty, matches(entry.regex, target: fullPath) {
                return entry.pattern
            }
            if !leafName.isEmpty, leafName != fullPath, matches(entry.regex, target: leafName) {
                return entry.pattern
            }
        }
        return nil
    }

    private func matches(_ regex: NSRegularExpression, target: String) -> Bool {
        guard !target.isEmpty else { return false }
        let range = NSRange(target.startIndex..<target.endIndex, in: target)
        return regex.firstMatch(in: target, options: [], range: range) != nil
    }

    private static func isHiddenComponent(_ component: String) -> Bool {
        component.hasPrefix(".") && component != "." && component != ".."
    }

    private static func normalizePath(_ raw: String) -> String {
        var path = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\\", with: "/")
        while path.hasPrefix("./") { path.removeFirst(2) }
        while path.hasPrefix("/") { path.removeFirst() }
        while path.hasSuffix("/") { path.removeLast() }
        return path
    }

    private static func compilePatterns(_ patterns: [String]) -> ([CompiledRegex], [RegexValidationResult]) {
        var compiled: [CompiledRegex] = []
        var invalid: [RegexValidationResult] = []
        for pattern in patterns {
            do {
                let regex = try NSRegularExpression(pattern: pattern, options: [])
                compiled.append(CompiledRegex(pattern: pattern, regex: regex))
            } catch {
                invalid.append(RegexValidationResult(pattern: pattern, isValid: false, errorMessage: error.localizedDescription))
            }
        }
        return (compiled, invalid)
    }
}

private extension String {
    var nonEmptyOrNil: String? { isEmpty ? nil : self }
}
