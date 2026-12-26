#if os(macOS)
import Combine
import FocalCore
import Foundation

/// Errors emitted when inbox triage prerequisites or snapshot operations fail.
public enum InboxTriageStoreError: LocalizedError, Sendable, Equatable {
    case missingActiveSpace
    case missingAPIKey
    case missingSnapshot
    case invalidSnapshotRef(String)
    case atomicWriteFailed(String)

    public var errorDescription: String? {
        switch self {
        case .missingActiveSpace:
            return "请先打开一个本地 Focal 仓库后再执行 AI 分拣。"
        case .missingAPIKey:
            return "尚未配置 DeepSeek API Key，请先在钥匙串弹窗中保存。"
        case .missingSnapshot:
            return "当前没有可回滚的本地安全快照。"
        case .invalidSnapshotRef(let ref):
            return "拒绝回滚非安全快照引用：\(ref)"
        case .atomicWriteFailed(let reason):
            return "原子写入失败：\(reason)"
        }
    }
}

/// Identifies a proposal deterministically in the split diff UI.
public struct TriageProposalRow: Identifiable, Sendable, Equatable {
    public let id: String
    public let proposal: InboxTriageProposal
    public let sourceRelativePath: String?
    public let isPrivacyLocked: Bool

    public init(id: String, proposal: InboxTriageProposal, sourceRelativePath: String?, isPrivacyLocked: Bool) {
        self.id = id
        self.proposal = proposal
        self.sourceRelativePath = sourceRelativePath
        self.isPrivacyLocked = isPrivacyLocked
    }
}

/// Coordinates inbox triage execution, privacy circuit-breaker verification,
/// `refs/focal-snapshots/*` creation before apply, and one-click atomic rollback.
@MainActor
public final class InboxTriageDiffStore: ObservableObject {
    @Published public private(set) var inputItems: [TriageInputItem] = []
    @Published public private(set) var rows: [TriageProposalRow] = []
    @Published public private(set) var skippedItems: [TriageSkippedItem] = []
    @Published public var selectedIDs: Set<String> = []
    @Published public var focusedID: String?
    @Published public private(set) var latestSnapshotRef: GitSnapshotRef?
    @Published public private(set) var lastModel: String?
    @Published public private(set) var isRunning = false
    @Published public private(set) var isApplying = false
    @Published public private(set) var statusMessage: String?
    @Published public private(set) var errorMessage: String?
    @Published public private(set) var hasAPIKeyConfigured = false

    public let configuration: DeepSeekConfiguration
    private let keychainVault: any KeychainVaultPort
    private let customProvider: (any AIProviderPort)?
    private let localBackup = InboxTriageLocalBackup()
    private var anchorToPath: [String: String] = [:]

    public init(
        configuration: DeepSeekConfiguration = DeepSeekConfiguration(),
        keychainVault: any KeychainVaultPort = SystemKeychainVault(),
        provider: (any AIProviderPort)? = nil
    ) {
        self.configuration = configuration
        self.keychainVault = keychainVault
        self.customProvider = provider
    }

    public var focusedRow: TriageProposalRow? {
        guard let focusedID else { return rows.first }
        return rows.first(where: { $0.id == focusedID }) ?? rows.first
    }

    public var selectedApplicableCount: Int {
        rows.filter { selectedIDs.contains($0.id) && $0.proposal.diff.isChanged && !$0.isPrivacyLocked }.count
    }

    public func refreshAPIKeyStatus() {
        let hasLegacy: Bool
        if keychainVault is SystemKeychainVault && !FocalDonutStore.hasDeveloperSignature {
            hasLegacy = false
        } else {
            let secret = try? keychainVault.loadSecret(for: configuration.apiKeyAccount)
            hasLegacy = !(secret?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        }
        hasAPIKeyConfigured = hasLegacy || FocalDonutStore.shared.hasConfiguredRemoteKey
    }

    public func saveAPIKey(_ rawKey: String) throws {
        let trimmed = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw KeychainVaultError.emptySecret }
        try keychainVault.saveSecret(trimmed, for: configuration.apiKeyAccount)
        refreshAPIKeyStatus()
        statusMessage = "DeepSeek API Key 已安全保存至钥匙串（不写入仓库或日志）。"
        errorMessage = nil
    }

    public func loadInboxItems(from coordinator: AppCoordinator) {
        refreshAPIKeyStatus()
        let tasks = coordinator.searchResults ?? coordinator.snapshot?.tasks ?? []
        var items: [TriageInputItem] = []
        var mapping: [String: String] = [:]
        items.reserveCapacity(tasks.count)

        for task in tasks {
            let anchor = task.anchorID.rawValue
            let fallbackLine = "- \(task.status.dslToken) \(task.title) ^\(anchor)"
            let line = task.rawLine.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? fallbackLine : task.rawLine
            items.append(TriageInputItem(anchorID: anchor, originalLine: line, tags: task.meta.tags, isPrivate: task.meta.isPrivate))
            mapping[anchor] = task.projectPath
        }
        inputItems = items
        anchorToPath = mapping
        statusMessage = "已加载 \(items.count) 条待分拣任务（#private/@local 将在本地物理熔断）。"
        errorMessage = nil
    }

    public func isPrivacyLocked(_ item: TriageInputItem) -> Bool {
        item.isPrivate || !TriageProposalDecoder.extractPrivacyMarkers(from: item.originalLine, tags: item.tags).isEmpty
    }

    public func runTriage() async {
        guard !inputItems.isEmpty else {
            errorMessage = "当前没有待分拣任务，请先加载当前任务。"
            return
        }
        let provider: any AIProviderPort
        if let customProvider {
            provider = customProvider
        } else if FocalDonutStore.shared.hasConfiguredRemoteKey || FocalDonutStore.shared.allowLocalForPrivate {
            provider = FocalDonutStore.shared.makeAIProviderPort()
        } else {
            refreshAPIKeyStatus()
            guard hasAPIKeyConfigured else {
                if inputItems.allSatisfy({ isPrivacyLocked($0) }) {
                    await executeRunner(using: DeepSeekProviderAdapter(configuration: configuration, keychainVault: keychainVault))
                    return
                }
                errorMessage = InboxTriageStoreError.missingAPIKey.localizedDescription
                return
            }
            provider = DeepSeekProviderAdapter(configuration: configuration, keychainVault: keychainVault)
        }
        await executeRunner(using: provider)
    }

    private func executeRunner(using provider: any AIProviderPort) async {
        isRunning = true
        errorMessage = nil
        statusMessage = "正在执行隐私熔断检查与结构化分拣…"
        defer { isRunning = false }

        do {
            let runner = TriagePromptRunner(provider: provider)
            let batch = try await runner.run(items: inputItems)
            let mapped = batch.proposals.enumerated().map { idx, proposal in
                let rowID = proposal.anchorID ?? "proposal-\(idx)"
                let locked = proposal.propagatesPrivacy
                    || !TriageProposalDecoder.extractPrivacyMarkers(from: proposal.diff.originalLine, tags: proposal.tags).isEmpty
                return TriageProposalRow(
                    id: rowID,
                    proposal: proposal,
                    sourceRelativePath: proposal.anchorID.flatMap { anchorToPath[$0] },
                    isPrivacyLocked: locked
                )
            }
            rows = mapped
            skippedItems = batch.circuitBreakerSkipped
            lastModel = batch.model
            selectedIDs = Set(mapped.filter { $0.proposal.diff.isChanged && !$0.isPrivacyLocked }.map(\.id))
            focusedID = mapped.first?.id
            statusMessage = "分拣完成：\(mapped.count) 条提案，\(skippedItems.count) 条因 #private/@local 零外发跳过。"
        } catch {
            errorMessage = error.localizedDescription
            statusMessage = nil
        }
    }

    public func toggleSelection(id: String) {
        if selectedIDs.contains(id) {
            selectedIDs.remove(id)
        } else {
            selectedIDs.insert(id)
        }
    }

    public func selectAllEligible() {
        selectedIDs = Set(rows.filter { $0.proposal.diff.isChanged && !$0.isPrivacyLocked }.map(\.id))
    }

    public func clearSelection() {
        selectedIDs.removeAll()
    }

    public func applySelectedProposals(coordinator: AppCoordinator) async {
        guard let space = coordinator.activeSpace else {
            errorMessage = InboxTriageStoreError.missingActiveSpace.localizedDescription
            return
        }
        let targets = rows.filter { selectedIDs.contains($0.id) && $0.proposal.diff.isChanged && !$0.isPrivacyLocked }
        guard !targets.isEmpty else {
            statusMessage = "没有可应用且已勾选的变更提案。"
            return
        }

        isApplying = true
        errorMessage = nil
        defer { isApplying = false }

        let repoURL = URL(fileURLWithPath: space.repoPath, isDirectory: true).standardizedFileURL
        let label = "triage-\(Int(Date().timeIntervalSince1970))"
        do {
            let backup = localBackup
            let snapshot = try await Task.detached(priority: .userInitiated) {
                try backup.createSnapshot(repoURL: repoURL, label: label)
            }.value
            latestSnapshotRef = snapshot

            let appliedCount = try await Task.detached(priority: .userInitiated) {
                try Self.applyLinesAtomically(targets: targets, repoURL: repoURL)
            }.value
            await Task.detached(priority: .userInitiated) {
                backup.recordPostApplyState(refName: snapshot.name, repoURL: repoURL)
            }.value

            await coordinator.reindexAll()
            selectedIDs.subtract(targets.map(\.id))
            statusMessage = "已创建本地安全快照 \(snapshot.name) 并原子应用 \(appliedCount) 条提案。"
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func rollbackLatestSnapshot(coordinator: AppCoordinator) async {
        guard let space = coordinator.activeSpace else {
            errorMessage = InboxTriageStoreError.missingActiveSpace.localizedDescription
            return
        }
        guard let snapshot = latestSnapshotRef else {
            errorMessage = InboxTriageStoreError.missingSnapshot.localizedDescription
            return
        }
        guard snapshot.name.hasPrefix(InboxTriageLocalBackup.refPrefix) else {
            errorMessage = InboxTriageStoreError.invalidSnapshotRef(snapshot.name).localizedDescription
            return
        }

        isApplying = true
        errorMessage = nil
        defer { isApplying = false }

        let repoURL = URL(fileURLWithPath: space.repoPath, isDirectory: true).standardizedFileURL
        do {
            let backup = localBackup
            try await Task.detached(priority: .userInitiated) {
                try backup.rollback(toRef: snapshot.name, repoURL: repoURL)
            }.value
            await coordinator.reindexAll()
            statusMessage = "已原子回滚至本地安全快照 \(snapshot.name)。"
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private nonisolated static func applyLinesAtomically(targets: [TriageProposalRow], repoURL: URL) throws -> Int {
        var applied = 0
        var legacyTargets: [TriageProposalRow] = []
        for row in targets {
            if try InboxTriagePathCApplier.applyIfPathC(row: row, repoURL: repoURL) {
                applied += 1
            } else {
                legacyTargets.append(row)
            }
        }
        let grouped = Dictionary(grouping: legacyTargets) { $0.sourceRelativePath ?? "" }
        for (relPath, fileRows) in grouped where !relPath.isEmpty {
            let validPath = try RelativePathValidator.validate(relPath)
            let fileURL = repoURL.appendingPathComponent(validPath)
            let original = try String(contentsOf: fileURL, encoding: .utf8)
            var lines = original.components(separatedBy: "\n")
            var fileChanged = false

            for row in fileRows {
                let targetLine = row.proposal.diff.targetLine
                if let anchor = row.proposal.anchorID, !anchor.isEmpty {
                    let token = "^\(anchor)"
                    if let idx = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces).hasSuffix(token) }) {
                        lines[idx] = targetLine
                        applied += 1
                        fileChanged = true
                        continue
                    }
                }
                if let idx = lines.firstIndex(where: { $0 == row.proposal.diff.originalLine }) {
                    lines[idx] = targetLine
                    applied += 1
                    fileChanged = true
                }
            }

            if fileChanged {
                let updated = lines.joined(separator: "\n")
                let tempURL = fileURL.deletingLastPathComponent().appendingPathComponent(".tmp-\(UUID().uuidString)-\(fileURL.lastPathComponent)")
                do {
                    try Data(updated.utf8).write(to: tempURL, options: [])
                    let rc = tempURL.path.withCString { src in fileURL.path.withCString { dst in rename(src, dst) } }
                    guard rc == 0 else { throw InboxTriageStoreError.atomicWriteFailed("errno \(errno)") }
                } catch {
                    try? FileManager.default.removeItem(at: tempURL)
                    throw error
                }
            }
        }
        return applied
    }
}
#endif
