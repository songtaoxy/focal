import Foundation
import DonutKit

/// Manages Focal's isolated DonutKit directories, dual-layer instructions JSON,
/// built-in manual snapshots, and `.ai/skills/*.md` skill library operations.
public struct FocalDonutAssets: Sendable {
    public let storagePaths: DonutHostStoragePaths
    public let latestBuiltInManual: DonutBuiltInManualDocument
    public let builtInSkills: [DonutSkill]
    public let builtInSkillIDs: Set<String>

    public init(
        storagePaths: DonutHostStoragePaths = DonutHostStoragePaths(hostID: .focal),
        latestBuiltInManual: DonutBuiltInManualDocument = FocalDonutDefaults.builtInManual,
        builtInSkills: [DonutSkill] = FocalDonutDefaults.skills
    ) {
        self.storagePaths = storagePaths
        self.latestBuiltInManual = latestBuiltInManual
        self.builtInSkills = builtInSkills
        self.builtInSkillIDs = Set(builtInSkills.map(\.id))
    }

    public var userSkillLibrary: DonutSkillLibrary {
        DonutSkillLibrary(rootDirectory: storagePaths.userSkillsDirectory)
    }

    public func ensureLayout(fileManager: FileManager = .default) {
        try? storagePaths.ensureDirectoriesExist(fileManager: fileManager)
        seedBuiltInSkillSnapshots(fileManager: fileManager)
    }

    public func loadAndReconcileInstructions(fileManager: FileManager = .default) -> DonutInstructionsConfig {
        let url = storagePaths.instructionsFileURL
        let fileExists = fileManager.fileExists(atPath: url.path)
        var config: DonutInstructionsConfig
        if fileExists, let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode(DonutInstructionsConfig.self, from: data) {
            config = decoded
        } else {
            config = DonutInstructionsConfig()
        }
        let didReconcile = config.reconcile(with: latestBuiltInManual)
        if !fileExists || didReconcile {
            saveInstructions(config, fileManager: fileManager)
        }
        return config
    }

    public func saveInstructions(_ config: DonutInstructionsConfig, fileManager: FileManager = .default) {
        do {
            try fileManager.createDirectory(at: storagePaths.configDirectory, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(config)
            try data.write(to: storagePaths.instructionsFileURL, options: .atomic)
        } catch {
            // Best-effort atomic persistence for host instructions
        }
    }

    public func loadUserSkills() throws -> [DonutSkill] {
        try userSkillLibrary.loadAll()
    }

    @discardableResult
    public func saveUserSkill(_ skill: DonutSkill) throws -> URL {
        try userSkillLibrary.save(skill)
    }

    @discardableResult
    public func importUserSkill(from url: URL, overwrite: Bool = true) throws -> DonutSkill {
        try userSkillLibrary.importSkill(from: url, defaultHost: .focal, overwrite: overwrite)
    }

    public func deleteUserSkill(id: String) throws {
        try userSkillLibrary.delete(id: id)
    }

    public func mergedSkills(userSkills: [DonutSkill]) -> [DonutSkill] {
        var result = builtInSkills
        var seen = builtInSkillIDs
        for skill in userSkills where seen.insert(skill.id).inserted {
            result.append(skill)
        }
        return result
    }

    public func seedBuiltInSkillSnapshots(fileManager: FileManager = .default) {
        let dir = storagePaths.builtInSkillsDirectory
        try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        for skill in builtInSkills {
            let safeName = DonutSkillLibrary.slugifySkillID(skill.id)
            let target = dir.appendingPathComponent("\(safeName).md")
            let data = Data(DonutSkillLibrary.renderMarkdown(skill).utf8)
            if let existing = try? Data(contentsOf: target), existing == data {
                continue
            }
            try? data.write(to: target, options: .atomic)
        }
    }
}

@MainActor
extension FocalDonutStore {
    public var storagePaths: DonutHostStoragePaths { assets.storagePaths }
    public var latestBuiltInManual: DonutBuiltInManualDocument { assets.latestBuiltInManual }
    public var builtInSkills: [DonutSkill] { assets.builtInSkills }

    public var sessionContinuityPolicy: DonutSessionContinuityPolicy {
        get { instructions.sessionContinuity }
        set { instructions.sessionContinuity = newValue }
    }

    public func isBuiltInSkill(_ id: String) -> Bool {
        assets.builtInSkillIDs.contains(id)
    }

    public func composeSystemPrompt(
        activeSkill: DonutSkill? = nil,
        writeBackMode: String? = nil,
        contextSummary: String? = nil
    ) -> String {
        DonutPromptComposer.composeSystemPrompt(
            instructions: instructions,
            activeSkill: activeSkill,
            writeBackMode: writeBackMode,
            contextSummary: contextSummary
        )
    }

    public func reconcileBuiltInManual() {
        _ = instructions.reconcile(with: assets.latestBuiltInManual)
    }

    public func updateAppManual(_ newText: String) {
        instructions.updateAppManual(newText)
    }

    public func applyPendingBuiltInManualUpdate() {
        instructions.applyBuiltInUpdate(assets.latestBuiltInManual)
    }

    public func resetAppManualToDefault() {
        instructions.resetAppManualToDefault(assets.latestBuiltInManual)
    }

    public func updateUserCustomInstructions(_ text: String, isEnabled: Bool? = nil) {
        instructions.userCustomInstructions = text
        if let isEnabled {
            instructions.isUserCustomInstructionsEnabled = isEnabled
        }
    }

    public func reloadSkills(clearStatus: Bool = true) {
        do {
            userSkills = try assets.loadUserSkills()
            skills = assets.mergedSkills(userSkills: userSkills)
            if clearStatus {
                skillsStatusMessage = nil
            }
        } catch {
            skills = assets.mergedSkills(userSkills: userSkills)
            skillsStatusMessage = "读取技能目录失败：\(error.localizedDescription)"
        }
    }

    @discardableResult
    public func saveUserSkill(_ skill: DonutSkill) throws -> URL {
        let savedURL = try assets.saveUserSkill(skill)
        reloadSkills(clearStatus: false)
        skillsStatusMessage = "已保存技能「\(skill.name)」"
        return savedURL
    }

    @discardableResult
    public func importUserSkill(from url: URL, overwrite: Bool = true) throws -> DonutSkill {
        let imported = try assets.importUserSkill(from: url, overwrite: overwrite)
        reloadSkills(clearStatus: false)
        skillsStatusMessage = "已导入技能「\(imported.name)」"
        return imported
    }

    public func deleteUserSkill(id: String) throws {
        try assets.deleteUserSkill(id: id)
        reloadSkills(clearStatus: false)
        skillsStatusMessage = "已删除技能"
    }
}
