import Foundation
import SQLite3

/// Single-writer actor owning the read-write SQLite WAL connection and statement cache.
actor StoreWriteActor {
    private let connection: SQLiteConnection
    let stmtCache: PreparedStmtCache
    private let indexer: IncrementalIndexer
    let pathCIndexer: PathCStoreIndexer
    private let aggregator: SmartGridAggregator
    private(set) var writeGeneration: UInt64 = 0

    func bumpWriteGeneration() {
        writeGeneration &+= 1
    }

    init(path: String, pragmas: SQLitePragmaConfig = .standard) throws {
        let conn = try SQLiteConnection(path: path, readOnly: false, pragmas: pragmas)
        try SchemaMigrations.migrateIfNeeded(connection: conn)
        self.connection = conn
        let cache = PreparedStmtCache(connection: conn)
        self.stmtCache = cache
        self.indexer = IncrementalIndexer(connection: conn, stmtCache: cache)
        self.pathCIndexer = PathCStoreIndexer(connection: conn, stmtCache: cache)
        self.aggregator = SmartGridAggregator(connection: conn, stmtCache: cache)
    }

    func upsertDocument(
        _ document: ParsedDocument,
        fileMtime: Double,
        contentHash: String
    ) throws -> Bool {
        let didWrite = try indexer.upsertDocument(document, fileMtime: fileMtime, contentHash: contentHash)
        if didWrite {
            writeGeneration &+= 1
        }
        return didWrite
    }

    func deleteDocument(projectPath: String) throws {
        try indexer.deleteDocument(projectPath: projectPath)
        writeGeneration &+= 1
    }

    func syncPathCRepository(_ scan: PathCRepositoryScan) throws -> Int {
        let changed = try pathCIndexer.syncRepository(scan)
        if changed > 0 { writeGeneration &+= 1 }
        return changed
    }

    func fetchTaskFilePath(anchorID: AnchorID) throws -> String? {
        try pathCIndexer.fetchTaskFilePath(anchorID: anchorID)
    }

    func fetchProjectsWithCounts(includePrivate: Bool) throws -> (projects: [ProjectNode], taskCounts: [String: Int]) {
        try PathCStoreIndexer.fetchProjectsWithCounts(stmtCache: stmtCache, includePrivate: includePrivate)
    }

    func fetchTaskBodyMarkdown(anchorID: AnchorID) throws -> String? {
        try PathCStoreIndexer.fetchTaskBodyMarkdown(stmtCache: stmtCache, anchorID: anchorID)
    }

    func queryGrid(
        filter: TaskFilter,
        groupBy: TaskGroupKey,
        sortBy: TaskSortKey
    ) throws -> TaskGridSnapshot {
        try aggregator.queryGrid(filter: filter, groupBy: groupBy, sortBy: sortBy)
    }

    func queryRollup(
        filter: TaskFilter,
        groupBy: TaskGroupKey
    ) throws -> (groups: [TaskGroupRollup], total: TaskGroupRollup) {
        try aggregator.queryRollup(filter: filter, groupBy: groupBy)
    }

    func queryAnalytics(
        includePrivate: Bool = true,
        referenceDate: String? = nil
    ) throws -> WorkspaceAnalyticsReport {
        try aggregator.queryAnalytics(includePrivate: includePrivate, referenceDate: referenceDate)
    }

    func searchFTS(query: String, limit: Int) throws -> [TaskNode] {
        try aggregator.searchFTS(query: query, limit: limit)
    }

    func fetchTask(anchorID: AnchorID) throws -> TaskNode? {
        try aggregator.fetchTask(anchorID: anchorID)
    }

    func readPragmaInt64(_ pragmaName: String) throws -> Int64 {
        try connection.querySingleInt64("PRAGMA \(pragmaName);")
    }

    func readJournalMode() throws -> String {
        try stmtCache.withStatement("PRAGMA journal_mode;") { stmt, _ in
            guard sqlite3_step(stmt) == SQLITE_ROW else { return "" }
            return SQLiteConnection.columnString(stmt, at: 0)
        }
    }

    func close() {
        stmtCache.clearAll()
        connection.close()
    }
}

/// Dedicated read-only actor backed by an independent WAL snapshot handle.
actor StoreReadActor {
    private let connection: SQLiteConnection
    let stmtCache: PreparedStmtCache
    private let aggregator: SmartGridAggregator

    init(path: String, pragmas: SQLitePragmaConfig = .standard) throws {
        let conn = try SQLiteConnection(path: path, readOnly: true, pragmas: pragmas)
        self.connection = conn
        let cache = PreparedStmtCache(connection: conn)
        self.stmtCache = cache
        self.aggregator = SmartGridAggregator(connection: conn, stmtCache: cache)
    }

    func queryGrid(
        filter: TaskFilter,
        groupBy: TaskGroupKey,
        sortBy: TaskSortKey
    ) throws -> TaskGridSnapshot {
        try aggregator.queryGrid(filter: filter, groupBy: groupBy, sortBy: sortBy)
    }

    func queryRollup(
        filter: TaskFilter,
        groupBy: TaskGroupKey
    ) throws -> (groups: [TaskGroupRollup], total: TaskGroupRollup) {
        try aggregator.queryRollup(filter: filter, groupBy: groupBy)
    }

    func queryAnalytics(
        includePrivate: Bool = true,
        referenceDate: String? = nil
    ) throws -> WorkspaceAnalyticsReport {
        try aggregator.queryAnalytics(includePrivate: includePrivate, referenceDate: referenceDate)
    }

    func searchFTS(query: String, limit: Int) throws -> [TaskNode] {
        try aggregator.searchFTS(query: query, limit: limit)
    }

    func fetchTask(anchorID: AnchorID) throws -> TaskNode? {
        try aggregator.fetchTask(anchorID: anchorID)
    }

    func fetchProjectsWithCounts(includePrivate: Bool) throws -> (projects: [ProjectNode], taskCounts: [String: Int]) {
        try PathCStoreIndexer.fetchProjectsWithCounts(stmtCache: stmtCache, includePrivate: includePrivate)
    }

    func fetchTaskBodyMarkdown(anchorID: AnchorID) throws -> String? {
        try PathCStoreIndexer.fetchTaskBodyMarkdown(stmtCache: stmtCache, anchorID: anchorID)
    }

    func close() {
        stmtCache.clearAll()
        connection.close()
    }
}

/// Production `TaskStorePort` implementation: single-writer WAL actor + read-only snapshot handle.
public final class FocalTaskStore: TaskStorePort, Sendable {
    let writer: StoreWriteActor
    let reader: StoreReadActor?
    public let databasePath: String

    public init(path: String = ":memory:", pragmas: SQLitePragmaConfig = .standard) throws {
        self.databasePath = path
        self.writer = try StoreWriteActor(path: path, pragmas: pragmas)
        if path == ":memory:" {
            self.reader = nil
        } else {
            self.reader = try StoreReadActor(path: path, pragmas: pragmas)
        }
    }

    public convenience init(databaseURL: URL, pragmas: SQLitePragmaConfig = .standard) throws {
        try self.init(path: databaseURL.path, pragmas: pragmas)
    }

    public func upsertDocument(_ document: ParsedDocument, fileMtime: Double, contentHash: String) async throws {
        _ = try await writer.upsertDocument(document, fileMtime: fileMtime, contentHash: contentHash)
    }

    /// Returns `true` when rows were rewritten, `false` when `(fileMtime, contentHash)` matched unchanged.
    public func upsertDocumentIfChanged(
        _ document: ParsedDocument,
        fileMtime: Double,
        contentHash: String
    ) async throws -> Bool {
        try await writer.upsertDocument(document, fileMtime: fileMtime, contentHash: contentHash)
    }

    public func deleteDocument(projectPath: String) async throws {
        try await writer.deleteDocument(projectPath: projectPath)
    }

    /// Synchronizes a scanned Path C repository (`inbox/`, `areas/`, `archive/YYYY-MM/`) into SQLite.
    @discardableResult
    public func syncPathCRepository(_ scan: PathCRepositoryScan) async throws -> Int {
        try await writer.syncPathCRepository(scan)
    }

    /// Returns the Path C relative `.md` file path for a task, or `nil` for legacy inline tasks.
    public func fetchTaskFilePath(anchorID: AnchorID) async throws -> String? {
        try await writer.fetchTaskFilePath(anchorID: anchorID)
    }

    /// Queries all indexed projects and non-archived per-project task counts from SQLite.
    public func fetchProjectsWithCounts(
        includePrivate: Bool = true
    ) async throws -> (projects: [ProjectNode], taskCounts: [String: Int]) {
        if let reader {
            return try await reader.fetchProjectsWithCounts(includePrivate: includePrivate)
        }
        return try await writer.fetchProjectsWithCounts(includePrivate: includePrivate)
    }

    /// Reads the indexed Markdown body for a Path C single-task `.md` file, or `nil` for legacy inline tasks.
    public func fetchTaskBodyMarkdown(anchorID: AnchorID) async throws -> String? {
        if let reader {
            return try await reader.fetchTaskBodyMarkdown(anchorID: anchorID)
        }
        return try await writer.fetchTaskBodyMarkdown(anchorID: anchorID)
    }

    public func queryGrid(
        filter: TaskFilter = .all,
        groupBy: TaskGroupKey = .none,
        sortBy: TaskSortKey = .lineOrder
    ) async throws -> TaskGridSnapshot {
        if let reader {
            return try await reader.queryGrid(filter: filter, groupBy: groupBy, sortBy: sortBy)
        }
        return try await writer.queryGrid(filter: filter, groupBy: groupBy, sortBy: sortBy)
    }

    /// Pure SQLite covering-index leaf-only rollup aggregation without full `TaskNode` hydration.
    public func queryRollup(
        filter: TaskFilter = .all,
        groupBy: TaskGroupKey = .none
    ) async throws -> (groups: [TaskGroupRollup], total: TaskGroupRollup) {
        if let reader {
            return try await reader.queryRollup(filter: filter, groupBy: groupBy)
        }
        return try await writer.queryRollup(filter: filter, groupBy: groupBy)
    }

    /// Computes a workspace-wide analytics snapshot over the derived SQLite index.
    public func queryAnalytics(
        includePrivate: Bool = true,
        referenceDate: String? = nil
    ) async throws -> WorkspaceAnalyticsReport {
        if let reader {
            return try await reader.queryAnalytics(includePrivate: includePrivate, referenceDate: referenceDate)
        }
        return try await writer.queryAnalytics(includePrivate: includePrivate, referenceDate: referenceDate)
    }

    public func searchFTS(query: String, limit: Int = 50) async throws -> [TaskNode] {
        if let reader {
            return try await reader.searchFTS(query: query, limit: limit)
        }
        return try await writer.searchFTS(query: query, limit: limit)
    }

    public func fetchTask(anchorID: AnchorID) async throws -> TaskNode? {
        if let reader {
            return try await reader.fetchTask(anchorID: anchorID)
        }
        return try await writer.fetchTask(anchorID: anchorID)
    }

    public func schemaVersion() async throws -> Int64 {
        try await writer.readPragmaInt64("user_version")
    }

    public func journalMode() async throws -> String {
        try await writer.readJournalMode()
    }

    public func close() async {
        await reader?.close()
        await writer.close()
    }
}
