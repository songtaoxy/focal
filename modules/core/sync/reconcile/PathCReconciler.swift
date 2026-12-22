import Foundation

/// Summary emitted after `PathCReconciler` drains `_inbox_spool/` and `_ops_wal/` onto disk.
public struct PathCReconcileReport: Sendable, Equatable {
    public let createdTaskPaths: [String]
    public let patchedTaskPaths: [String]
    public let movedTaskPaths: [(from: String, to: String)]
    public let archivedTaskPaths: [String]
    public let skippedOps: Int

    public static func == (lhs: PathCReconcileReport, rhs: PathCReconcileReport) -> Bool {
        lhs.createdTaskPaths == rhs.createdTaskPaths &&
        lhs.patchedTaskPaths == rhs.patchedTaskPaths &&
        lhs.archivedTaskPaths == rhs.archivedTaskPaths &&
        lhs.skippedOps == rhs.skippedOps &&
        lhs.movedTaskPaths.count == rhs.movedTaskPaths.count &&
        zip(lhs.movedTaskPaths, rhs.movedTaskPaths).allSatisfy { $0.from == $1.from && $0.to == $1.to }
    }
}

/// Packed JSON snapshot replacing 10,000 bare mirror files inside `mirror/`.
public struct PathCSyncSnapshot: Sendable, Codable, Equatable {
    public static let defaultFileName = "focal_pathc_snapshot.json"
    public let schemaVersion: Int
    public let generatedAtISO8601: String
    public let projects: [ProjectNode]
    public let tasks: [TaskFileDocument]

    public init(
        schemaVersion: Int = 2,
        generatedAtISO8601: String,
        projects: [ProjectNode],
        tasks: [TaskFileDocument]
    ) {
        self.schemaVersion = schemaVersion
        self.generatedAtISO8601 = generatedAtISO8601
        self.projects = projects
        self.tasks = tasks
    }
}

private struct QuickCaptureSpoolPayload: Decodable {
    let type: String
    let anchorID: String?
    let text: String
    let createdAtISO8601: String?
}

/// Consumes `_inbox_spool/` and `_ops_wal/` HLC deltas and reconciles them onto Path C single-task `.md` files.
public struct PathCReconciler: Sendable {
    public let repository: TaskFileRepository

    public init(repository: TaskFileRepository) {
        self.repository = repository
    }

    /// Reconciles spool envelopes and HLC-sorted WAL operations idempotently onto disk.
    public func reconcile(
        spoolEnvelopes: [SyncEnvelope],
        walOperations: [WalOperation],
        defaultMonthKey: String
    ) throws -> PathCReconcileReport {
        var scan = repository.scanRepository()
        var byAnchor = Dictionary(uniqueKeysWithValues: scan.taskFiles.map { ($0.anchorID, $0) })
        var created: [String] = []
        var patched: Set<String> = []
        var moved: [(from: String, to: String)] = []
        var archived: [String] = []
        var skipped = 0

        let decoder = JSONDecoder()
        for env in spoolEnvelopes {
            guard !SpoolCodec.requiresIsolation(env) else { skipped += 1; continue }
            if let quick = try? decoder.decode(QuickCaptureSpoolPayload.self, from: env.payload),
               quick.type == "quick_capture" {
                let title = quick.text.trimmingCharacters(in: .whitespacesAndNewlines)
                let anchor = quick.anchorID.flatMap { AnchorID(rawValue: $0) } ?? env.anchorID
                if title.isEmpty { skipped += 1; continue }
                if byAnchor[anchor] == nil {
                    let doc = try repository.createTask(
                        title: title,
                        projectPath: "inbox",
                        anchorID: anchor,
                        timestamp: quick.createdAtISO8601
                    )
                    byAnchor[doc.anchorID] = doc
                    created.append(doc.filePath)
                }
            } else if let op = try? decoder.decode(WalOperation.self, from: env.payload), op.field == .title, let title = op.value {
                if byAnchor[op.anchorID] == nil {
                    let doc = try repository.createTask(
                        title: title,
                        projectPath: "inbox",
                        anchorID: op.anchorID,
                        orderKey: TaskTreeKeys.formatOrder(Double(op.hlc.physicalMs))
                    )
                    byAnchor[doc.anchorID] = doc
                    created.append(doc.filePath)
                }
            } else if let text = String(data: env.payload, encoding: .utf8), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                if byAnchor[env.anchorID] == nil {
                    let doc = try repository.createTask(
                        title: text.trimmingCharacters(in: .whitespacesAndNewlines),
                        projectPath: "inbox",
                        anchorID: env.anchorID
                    )
                    byAnchor[doc.anchorID] = doc
                    created.append(doc.filePath)
                }
            } else {
                skipped += 1
            }
        }

        let merged = FieldLevelCRDTMerger.merge(FieldLevelCRDTMerger.filterSyncable(walOperations))
        let registers = merged.values
            .flatMap(\.fields.values)
            .sorted { lhs, rhs in
                if lhs.hlc != rhs.hlc { return lhs.hlc < rhs.hlc }
                if lhs.deviceID != rhs.deviceID { return lhs.deviceID < rhs.deviceID }
                return lhs.opID < rhs.opID
            }
        for reg in registers {
            let anchorID = reg.key.anchorID
            let field = reg.key.field
            guard let current = byAnchor[anchorID] else {
                if field == .title, let title = reg.value {
                    let doc = try repository.createTask(title: title, projectPath: "inbox", anchorID: anchorID)
                    byAnchor[doc.anchorID] = doc
                    created.append(doc.filePath)
                } else {
                    skipped += 1
                }
                continue
            }
            if field == .projectPath, let target = reg.value, !target.isEmpty {
                scan = repository.scanRepository()
                let stepMoves = try repository.moveTaskTree(rootAnchorID: anchorID, toProjectPath: target, allTasks: scan.taskFiles)
                moved.append(contentsOf: stepMoves)
                for m in stepMoves {
                    if let idx = scan.taskFiles.firstIndex(where: { $0.filePath == m.from }),
                       let refreshed = try? TaskFrontmatterCodec.parse(data: Data(contentsOf: repository.repoRoot.appendingPathComponent(m.to)), filePath: m.to) {
                        byAnchor[scan.taskFiles[idx].anchorID] = refreshed
                    }
                }
                continue
            }
            if field == .archived, reg.value == "true" {
                scan = repository.scanRepository()
                let paths = try repository.archiveTaskTree(rootAnchorID: anchorID, monthKey: defaultMonthKey, allTasks: scan.taskFiles)
                archived.append(contentsOf: paths)
                continue
            }
            guard let patch = makePatch(for: reg) else { skipped += 1; continue }
            let updated = try repository.patchTask(relativePath: current.filePath, patch: patch)
            byAnchor[updated.anchorID] = updated
            patched.insert(updated.filePath)
        }

        return PathCReconcileReport(
            createdTaskPaths: created,
            patchedTaskPaths: patched.sorted(),
            movedTaskPaths: moved,
            archivedTaskPaths: archived,
            skippedOps: skipped
        )
    }

    /// Exports a single packed JSON snapshot to avoid 10k bare `.md` files in iCloud `mirror/`.
    public func exportSnapshot(isoTimestamp: String) throws -> Data {
        let scan = repository.scanRepository()
        let snapshot = PathCSyncSnapshot(
            generatedAtISO8601: isoTimestamp,
            projects: scan.projects,
            tasks: scan.taskFiles
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(snapshot)
    }

    private func makePatch(for op: FieldRegister) -> TaskFilePatch? {
        switch op.key.field {
        case .status:
            guard let v = op.value, let st = TaskStatus(rawValue: v) else { return nil }
            return TaskFilePatch(newStatus: st)
        case .title:
            return op.value.map { TaskFilePatch(newTitle: $0) }
        case .priority:
            if let v = op.value, let p = Priority(rawValue: v.lowercased()) {
                return TaskFilePatch(newPriority: p)
            }
            return TaskFilePatch(clearPriority: true)
        case .tags:
            let tags = op.value?.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } ?? []
            return TaskFilePatch(newTags: tags)
        case .due:
            return op.value.map { TaskFilePatch(newDue: $0) } ?? TaskFilePatch(clearDue: true)
        case .scheduled:
            return op.value.map { TaskFilePatch(newScheduled: $0) } ?? TaskFilePatch(clearScheduled: true)
        case .done:
            return op.value.map { TaskFilePatch(newDone: $0) } ?? TaskFilePatch(clearDone: true)
        case .remind:
            return op.value.map { TaskFilePatch(newRemind: $0) } ?? TaskFilePatch(clearRemind: true)
        case .est:
            return op.value.flatMap(Int.init).map { TaskFilePatch(newEstimatedMinutes: $0) } ?? TaskFilePatch(clearEstimatedMinutes: true)
        case .act:
            return op.value.flatMap(Int.init).map { TaskFilePatch(newActualMinutes: $0) } ?? TaskFilePatch(clearActualMinutes: true)
        case .rec:
            return op.value.map { TaskFilePatch(newRecurrence: $0) } ?? TaskFilePatch(clearRecurrence: true)
        case .customColumn:
            guard let key = op.key.columnKey, !key.isEmpty else { return nil }
            return TaskFilePatch(customColumnUpdates: [key: op.value])
        case .section:
            return TaskFilePatch(newSection: op.value ?? "")
        case .parent:
            let p = op.value.flatMap { $0.isEmpty || $0 == "null" ? nil : AnchorID(rawValue: $0) }
            return TaskFilePatch(newParent: .some(p))
        case .order:
            return op.value.map { TaskFilePatch(newOrderKey: $0) }
        case .body, .notes:
            return TaskFilePatch(newBodyMarkdown: op.value ?? "")
        case .archivedFrom:
            return op.value.map { TaskFilePatch(newArchivedFrom: $0) } ?? TaskFilePatch(clearArchivedFrom: true)
        case .projectPath, .archived:
            return nil
        }
    }
}
