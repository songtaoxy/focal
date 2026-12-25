import Foundation
import Testing
@testable import FocalCore

@Suite("Focal Unified Vault Domain & Compiled Filter")
struct FocalVaultDomainTests {
    @Test("VaultFilterConfig normalizes entries and produces deterministic FNV-1a 64-bit signature")
    func filterNormalizationAndSignature() {
        let a = VaultFilterConfig(
            mode: .extend,
            skipHiddenItems: true,
            ignoredDirectories: [" node_modules/ ", "./build\\", "node_modules", ""],
            ignoredFiles: ["/.DS_Store", ".DS_Store", "  "],
            directoryRegexPatterns: ["^tmp", "^cache", "^tmp"],
            fileRegexPatterns: ["\\.bak$", "\\.tmp$"]
        )
        let b = VaultFilterConfig(
            mode: .extend,
            skipHiddenItems: true,
            ignoredDirectories: ["build", "node_modules"],
            ignoredFiles: [".DS_Store"],
            directoryRegexPatterns: ["^cache", "^tmp"],
            fileRegexPatterns: ["\\.tmp$", "\\.bak$"]
        )
        let normA = a.normalized()
        #expect(normA == b.normalized())
        #expect(normA.ignoredDirectories == ["build", "node_modules"])
        #expect(normA.signature.count == 16)
        #expect(a.signature == b.signature)

        let c = VaultFilterConfig(
            mode: .override,
            skipHiddenItems: true,
            ignoredDirectories: ["build", "node_modules"],
            ignoredFiles: [".DS_Store"],
            directoryRegexPatterns: ["^cache", "^tmp"],
            fileRegexPatterns: ["\\.tmp$", "\\.bak$"]
        )
        #expect(c.signature != a.signature)
        #expect(VaultFilterConfig.fnv1a64("") == 0xcbf29ce484222325)
    }

    @Test("Three-level filter policy resolves inherit, extend, and override")
    func filterPolicyResolution() {
        let global = VaultFilterConfig(
            mode: .override,
            skipHiddenItems: true,
            ignoredDirectories: [".git", "node_modules"],
            ignoredFiles: [".DS_Store"],
            directoryRegexPatterns: ["^_scratch"],
            fileRegexPatterns: ["\\.swp$"]
        )

        let inherited = VaultFilterConfig(
            mode: .inherit,
            skipHiddenItems: false,
            ignoredDirectories: ["custom-ignored"]
        ).resolved(against: global)
        #expect(inherited.skipHiddenItems == true)
        #expect(inherited.ignoredDirectories == [".git", "node_modules"])
        #expect(inherited.fileRegexPatterns == ["\\.swp$"])

        let extended = VaultFilterConfig(
            mode: .extend,
            skipHiddenItems: false,
            ignoredDirectories: ["vendor", "node_modules"],
            directoryRegexPatterns: ["^archive_tmp$"]
        ).resolved(against: global)
        #expect(extended.skipHiddenItems == false)
        #expect(extended.ignoredDirectories == [".git", "node_modules", "vendor"])
        #expect(extended.directoryRegexPatterns == ["^_scratch", "^archive_tmp$"])
        #expect(extended.ignoredFiles == [".DS_Store"])

        let overridden = VaultFilterConfig(
            mode: .override,
            skipHiddenItems: false,
            ignoredDirectories: ["only-this"]
        ).resolved(against: global)
        #expect(overridden.skipHiddenItems == false)
        #expect(overridden.ignoredDirectories == ["only-this"])
        #expect(overridden.ignoredFiles.isEmpty)
        #expect(overridden.directoryRegexPatterns.isEmpty)
    }

    @Test("VaultDescriptor supports multi-mount, clip defaults, and VaultSharedConfig round-trip")
    func vaultDescriptorAndSharedConfig() throws {
        let m1 = VaultFolderMount(id: "m1", name: "Main", path: "/vaults/main", isPrimary: true)
        let m2 = VaultFolderMount(id: "m2", name: "iCloud", path: "/icloud/notes", isICloudBacked: true)
        let vault = VaultDescriptor(
            id: "work/core",
            name: "Work",
            mounts: [m1, m2],
            clipSubdirectory: " /Clips/Inbox/ ",
            filterConfig: VaultFilterConfig(mode: .extend, ignoredDirectories: ["dist"]),
            isDefault: true
        )
        #expect(vault.primaryMount == m1)
        #expect(vault.primaryRootPath == "/vaults/main")
        #expect(vault.clipSubdirectory == "Clips/Inbox")
        #expect(vault.databaseFileName == "vault_work_core.sqlite")

        let legacyJSON = #"{"id":"v1","name":"Personal","mounts":[{"id":"p1","path":"/notes"}]}"#
        let decoded = try JSONDecoder().decode(VaultDescriptor.self, from: Data(legacyJSON.utf8))
        #expect(decoded.clipSubdirectory == "clips")
        #expect(decoded.filterConfig.mode == .inherit)
        #expect(decoded.mounts.first?.name == "p1")

        let shared = VaultSharedConfig(descriptor: vault, updatedAtISO8601: "2026-12-25T10:00:00Z")
        let sharedData = try JSONEncoder().encode(shared)
        let decodedShared = try JSONDecoder().decode(VaultSharedConfig.self, from: sharedData)
        #expect(decodedShared == shared)
        #expect(VaultSharedConfig.relativePath == ".focal/vault.json")

        let space = SpaceDescriptor(id: "s1", name: "Default", repoPath: "/repo", syncBusPath: "/bus", isDefault: true)
        let migrated = VaultDescriptor.from(space: space)
        #expect(migrated.toSpaceDescriptor() == space)
    }

    @Test("CompiledVaultFilter validates regexes, prunes directories, and reports preview reasons")
    func compiledFilterValidationAndPreview() {
        #expect(CompiledVaultFilter.validateRegex("^tmp/.*$").isValid)
        #expect(!CompiledVaultFilter.validateRegex("[unclosed").isValid)
        #expect(!CompiledVaultFilter.validateRegex("   ").isValid)

        let filter = CompiledVaultFilter(config: VaultFilterConfig(
            mode: .override,
            skipHiddenItems: true,
            ignoredDirectories: ["node_modules", "docs/private"],
            ignoredFiles: [".DS_Store", "README.skip.md"],
            directoryRegexPatterns: ["^_draft", "[bad-regex"],
            fileRegexPatterns: ["\\.bak$"]
        ))
        #expect(filter.invalidDirectoryPatterns.count == 1)
        #expect(filter.invalidFilePatterns.isEmpty)

        #expect(filter.shouldSkipDirectory(relativePath: ".obsidian"))
        #expect(filter.shouldSkipDirectory(relativePath: "apps/web/node_modules/pkg"))
        #expect(filter.shouldSkipDirectory(relativePath: "docs/private/sub"))
        #expect(filter.shouldSkipDirectory(relativePath: "areas/_draft_q4"))
        #expect(!filter.shouldSkipDirectory(relativePath: "areas/work"))

        let hiddenRes = filter.evaluatePreviewPath("areas/.cache/note.md", isDirectory: false)
        #expect(hiddenRes.isExcluded)
        #expect(hiddenRes.reason == .hiddenItem(component: ".cache"))

        let dirRuleRes = filter.evaluatePreviewPath("web/node_modules/a.md", isDirectory: false)
        #expect(dirRuleRes.isExcluded)
        #expect(dirRuleRes.reason == .ignoredDirectory(rule: "node_modules"))

        let dirRegexRes = filter.evaluatePreviewPath("areas/_draft_ideas", isDirectory: true)
        #expect(dirRegexRes.isExcluded)
        #expect(dirRegexRes.reason == .directoryRegex(pattern: "^_draft"))

        let fileRuleRes = filter.evaluatePreviewPath("areas/work/README.skip.md", isDirectory: false)
        #expect(fileRuleRes.isExcluded)
        #expect(fileRuleRes.reason == .ignoredFile(rule: "README.skip.md"))

        let fileRegexRes = filter.evaluatePreviewPath("areas/work/task.bak", isDirectory: false)
        #expect(fileRegexRes.isExcluded)
        #expect(fileRegexRes.reason == .fileRegex(pattern: "\\.bak$"))

        let allowedRes = filter.evaluatePreviewPath("areas/work/task.md", isDirectory: false)
        #expect(!allowedRes.isExcluded)
        #expect(allowedRes.reason == nil)

        let allowHidden = CompiledVaultFilter(config: VaultFilterConfig(mode: .override, skipHiddenItems: false))
        #expect(!allowHidden.shouldSkipDirectory(relativePath: ".notes"))
        #expect(!allowHidden.shouldSkipFile(relativePath: ".notes/a.md"))
    }

    @Test("ProjectNode and TaskFileDocument preserve backward-compatible JSON decoding")
    func entityBackwardCompatibility() throws {
        let project = ProjectNode(
            projectPath: "areas/work/alpha",
            title: "Alpha",
            projectID: "proj01",
            parentProjectID: "root",
            mountID: "m1",
            recordKind: .task
        )
        let projectData = try JSONEncoder().encode(project)
        #expect(try JSONDecoder().decode(ProjectNode.self, from: projectData) == project)

        let legacyProjectJSON = """
        {"projectPath":"areas/work/old","depth":0,"slug":"old","title":"Old","status":"active","orderKey":"a0"}
        """
        let legacyProject = try JSONDecoder().decode(ProjectNode.self, from: Data(legacyProjectJSON.utf8))
        #expect(legacyProject.projectID == nil)
        #expect(legacyProject.parentProjectID == nil)
        #expect(legacyProject.mountID == nil)
        #expect(legacyProject.recordKind == .task)

        let anchor = try #require(AnchorID(rawValue: "0a1b2c"))
        let doc = TaskFileDocument(
            anchorID: anchor,
            filePath: "clips/article.md",
            projectPath: "clips",
            title: "Article",
            projectID: "proj01",
            parentProjectID: "root",
            mountID: "m2",
            recordKind: .clip
        )
        let docData = try JSONEncoder().encode(doc)
        #expect(try JSONDecoder().decode(TaskFileDocument.self, from: docData) == doc)

        let legacyDocJSON = """
        {"anchorID":{"rawValue":"0a1b2c"},"filePath":"areas/work/a.md","projectPath":"areas/work","title":"Task"}
        """
        let legacyDoc = try JSONDecoder().decode(TaskFileDocument.self, from: Data(legacyDocJSON.utf8))
        #expect(legacyDoc.projectID == nil)
        #expect(legacyDoc.parentProjectID == nil)
        #expect(legacyDoc.mountID == nil)
        #expect(legacyDoc.recordKind == .task)
    }
}
