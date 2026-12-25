import Foundation

/// Negative cache recording plain `.md` files rejected by 1KB header sniffing until mtime or size changes.
public struct NegativeMtimeCache: Sendable, Equatable {
    public struct Entry: Sendable, Equatable {
        public let mtime: Double
        public let size: Int64

        public init(mtime: Double, size: Int64) {
            self.mtime = mtime
            self.size = size
        }
    }

    private var entries: [String: Entry]

    public init(entries: [String: Entry] = [:]) {
        self.entries = entries
    }

    public var count: Int { entries.count }

    /// Snapshot of cached non-record entries for persistence into SQLite `ignored_files_cache`.
    public var allEntries: [String: Entry] { entries }

    public func shouldSkip(absolutePath: String, mtime: Double, size: Int64) -> Bool {
        guard let existing = entries[absolutePath] else { return false }
        return abs(existing.mtime - mtime) < 1e-6 && existing.size == size
    }

    public mutating func recordNonRecord(absolutePath: String, mtime: Double, size: Int64) {
        entries[absolutePath] = Entry(mtime: mtime, size: size)
    }

    public mutating func remove(absolutePath: String) {
        entries.removeValue(forKey: absolutePath)
    }

    public mutating func prune(keeping activePaths: Set<String>) {
        entries = entries.filter { activePaths.contains($0.key) }
    }
}

/// Tree-resolved projection of a discovered `focal_project.md` / `_project.md` node.
public struct ScannedProjectTreeNode: Sendable, Equatable {
    public let node: ProjectNode
    public let resolvedParentID: String?
    public let resolvedDepth: Int
    public let isRootForced: Bool
    public let cycleBroken: Bool

    public init(
        node: ProjectNode,
        resolvedParentID: String?,
        resolvedDepth: Int,
        isRootForced: Bool,
        cycleBroken: Bool
    ) {
        self.node = node
        self.resolvedParentID = resolvedParentID
        self.resolvedDepth = resolvedDepth
        self.isRootForced = isRootForced
        self.cycleBroken = cycleBroken
    }
}

/// Aggregated result of scanning one or more mounted directories inside a `VaultDescriptor`.
public struct VaultScanResult: Sendable {
    public let vaultID: String
    public let projects: [ProjectNode]
    public let projectTree: [ScannedProjectTreeNode]
    public let records: [TaskFileDocument]
    public let tasks: [TaskFileDocument]
    public let clips: [TaskFileDocument]
    public let mtimesByPath: [String: Double]
    public let healedPaths: [String]
    public let skippedDirectories: [String]
    public let negativeCache: NegativeMtimeCache
    public let diagnostics: [String]
}

/// Multi-mount vault scanner with filter pruning, 1KB zero-copy sniffing, self-healing, and cycle-safe tree building.
public struct VaultDirectoryScanner: Sendable {
    public static let rootProjectID = "root"

    public let filter: CompiledVaultFilter
    public let generator: CrockfordBase32Generator
    public let healMissingIDs: Bool

    public init(
        filter: CompiledVaultFilter = CompiledVaultFilter(config: .defaultGlobal),
        generator: CrockfordBase32Generator = CrockfordBase32Generator(),
        healMissingIDs: Bool = true
    ) {
        self.filter = filter
        self.generator = generator
        self.healMissingIDs = healMissingIDs
    }

    /// Scans all mounted directories of `vault`, pruning excluded subtrees and ignoring plain notes.
    public func scan(
        vault: VaultDescriptor,
        negativeCache: NegativeMtimeCache = NegativeMtimeCache()
    ) -> VaultScanResult {
        let fm = FileManager.default
        var cache = negativeCache
        var seenAbsolutePaths = Set<String>()
        var rawProjects: [String: ProjectNode] = [:]
        var projectMetaPriority: [String: Bool] = [:] // true = focal_project.md
        var rawRecords: [TaskFileDocument] = []
        var mtimesByPath: [String: Double] = [:]
        var healedPaths: [String] = []
        var skippedDirectories: [String] = []
        var diagnostics: [String] = []

        let resourceKeys: [URLResourceKey] = [
            .isDirectoryKey,
            .contentModificationDateKey,
            .fileSizeKey,
        ]

        for mount in vault.mounts {
            let trimmedPath = mount.path.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedPath.isEmpty else { continue }
            let mountRoot = URL(fileURLWithPath: trimmedPath, isDirectory: true)
                .resolvingSymlinksInPath()
                .standardizedFileURL
            guard fm.fileExists(atPath: mountRoot.path) else {
                diagnostics.append("mount_missing:\(mount.id):\(trimmedPath)")
                continue
            }

            guard let enumerator = fm.enumerator(
                at: mountRoot,
                includingPropertiesForKeys: resourceKeys,
                options: []
            ) else {
                diagnostics.append("mount_unreadable:\(mount.id)")
                continue
            }

            for case let itemURL as URL in enumerator {
                let name = itemURL.lastPathComponent
                let relPath = Self.relativePath(of: itemURL, from: mountRoot)
                let vals = try? itemURL.resourceValues(forKeys: Set(resourceKeys))

                if name.hasPrefix(".") && name.hasSuffix(".icloud") {
                    try? fm.startDownloadingUbiquitousItem(at: itemURL)
                    continue
                }

                if vals?.isDirectory == true {
                    if filter.shouldSkipDirectory(relativePath: relPath, name: name) {
                        skippedDirectories.append("\(mount.id)::\(relPath)")
                        enumerator.skipDescendants()
                    }
                    continue
                }

                if filter.shouldSkipFile(relativePath: relPath, name: name) {
                    continue
                }
                guard itemURL.pathExtension.lowercased() == "md" else { continue }

                let standardizedFile = itemURL.resolvingSymlinksInPath().standardizedFileURL
                let absPath = standardizedFile.path
                seenAbsolutePaths.insert(absPath)
                let mtime = vals?.contentModificationDate?.timeIntervalSince1970 ?? 0
                let size = Int64(vals?.fileSize ?? 0)
                let compositeKey = "\(mount.id)::\(relPath)"

                if ProjectNodeCodec.isProjectMetaFile(name) {
                    let isCanonical = name == ProjectNodeCodec.metaFileName
                    let projectDir = ProjectNodeCodec.normalizeProjectPath(relPath)
                    let dirKey = "\(mount.id)::\(projectDir)"
                    if projectMetaPriority[dirKey] == true && !isCanonical {
                        continue
                    }
                    guard let rawData = try? Data(contentsOf: standardizedFile) else {
                        diagnostics.append("project_unreadable:\(compositeKey)")
                        continue
                    }
                    do {
                        let node: ProjectNode
                        if healMissingIDs && !mount.isReadOnly {
                            let healed = try ProjectNodeCodec.healMissingIDIfNeeded(
                                data: rawData,
                                projectPath: projectDir,
                                metaMtime: mtime,
                                mountID: mount.id,
                                generator: generator
                            )
                            if healed.didHeal {
                                try Self.writeAtomic(healed.data, to: standardizedFile)
                                healedPaths.append(compositeKey)
                            }
                            node = healed.node
                        } else {
                            node = try ProjectNodeCodec.parse(
                                data: rawData,
                                projectPath: projectDir,
                                metaMtime: mtime,
                                mountID: mount.id
                            )
                        }
                        rawProjects[dirKey] = node
                        projectMetaPriority[dirKey] = isCanonical
                        mtimesByPath[compositeKey] = mtime
                    } catch {
                        diagnostics.append("project_parse_failed:\(compositeKey)")
                    }
                    continue
                }

                if cache.shouldSkip(absolutePath: absPath, mtime: mtime, size: size) {
                    continue
                }
                let sniffed = RecordHeaderSniffer.sniff(url: standardizedFile)
                guard case let .matched(sniffedKind, _, _) = sniffed else {
                    cache.recordNonRecord(absolutePath: absPath, mtime: mtime, size: size)
                    continue
                }

                cache.remove(absolutePath: absPath)
                guard let rawData = try? Data(contentsOf: standardizedFile) else {
                    diagnostics.append("record_unreadable:\(compositeKey)")
                    continue
                }
                do {
                    let parsedDoc: TaskFileDocument
                    if healMissingIDs && !mount.isReadOnly {
                        let healed = try TaskFrontmatterCodec.healMissingMetadataIfNeeded(
                            data: rawData,
                            filePath: relPath,
                            ensureParentIDKey: true,
                            generator: generator
                        )
                        if healed.didHeal {
                            try Self.writeAtomic(healed.data, to: standardizedFile)
                            healedPaths.append(compositeKey)
                        }
                        parsedDoc = healed.document
                    } else {
                        parsedDoc = try TaskFrontmatterCodec.parse(
                            data: rawData,
                            filePath: relPath,
                            fallbackAnchorID: generator.generate()
                        )
                    }
                    rawRecords.append(Self.copyDocument(parsedDoc, mountID: mount.id, projectID: parsedDoc.projectID, kind: sniffedKind))
                    mtimesByPath[compositeKey] = mtime
                } catch {
                    diagnostics.append("record_parse_failed:\(compositeKey)")
                }
            }
        }

        cache.prune(keeping: seenAbsolutePaths)
        let treeResult = Self.buildProjectTree(from: Array(rawProjects.values))
        diagnostics.append(contentsOf: treeResult.diagnostics)
        let enrichedRecords = Self.attachProjectIDs(
            to: rawRecords,
            nodesByID: treeResult.nodesByID,
            nodesByMountPath: treeResult.nodesByMountPath
        )
        let sortedRecords = enrichedRecords.sorted {
            ($0.mountID ?? "", $0.filePath) < ($1.mountID ?? "", $1.filePath)
        }
        return VaultScanResult(
            vaultID: vault.id,
            projects: treeResult.tree.map(\.node),
            projectTree: treeResult.tree,
            records: sortedRecords,
            tasks: sortedRecords.filter { $0.recordKind == .task },
            clips: sortedRecords.filter { $0.recordKind == .clip },
            mtimesByPath: mtimesByPath,
            healedPaths: healedPaths.sorted(),
            skippedDirectories: skippedDirectories.sorted(),
            negativeCache: cache,
            diagnostics: diagnostics
        )
    }
}
