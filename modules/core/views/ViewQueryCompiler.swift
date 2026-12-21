import Foundation

/// Store-ready query plan compiled from a validated `ViewSpec`.
public struct CompiledViewQuery: Sendable, Equatable {
    public let specID: String
    public let filter: TaskFilter
    public let groupBy: TaskGroupKey
    public let sortBy: TaskSortKey
    public let columns: [String]
    public let showLeafRollup: Bool

    public init(
        specID: String,
        filter: TaskFilter,
        groupBy: TaskGroupKey,
        sortBy: TaskSortKey,
        columns: [String],
        showLeafRollup: Bool
    ) {
        self.specID = specID
        self.filter = filter
        self.groupBy = groupBy
        self.sortBy = sortBy
        self.columns = columns
        self.showLeafRollup = showLeafRollup
    }
}

/// Immutable view snapshot combining the spec, compiled query, and store grid result.
public struct ViewSnapshot: Sendable, Equatable {
    public let spec: ViewSpec
    public let query: CompiledViewQuery
    public let grid: TaskGridSnapshot

    public init(spec: ViewSpec, query: CompiledViewQuery, grid: TaskGridSnapshot) {
        self.spec = spec
        self.query = query
        self.grid = grid
    }

    public var effectiveGroups: [TaskGroupRollup] {
        spec.showLeafRollup ? grid.groups : []
    }

    public var effectiveTotalRollup: TaskGroupRollup? {
        spec.showLeafRollup ? grid.totalRollup : nil
    }
}

/// Compiles declarative `ViewSpec` presets into `TaskStorePort.queryGrid` calls.
public enum ViewQueryCompiler: Sendable {
    public static func compile(_ spec: ViewSpec) throws -> CompiledViewQuery {
        try spec.validate()
        return CompiledViewQuery(
            specID: spec.id,
            filter: spec.filter.toTaskFilter(),
            groupBy: spec.groupBy.asTaskGroupKey,
            sortBy: spec.sortBy,
            columns: spec.columns,
            showLeafRollup: spec.showLeafRollup
        )
    }

    public static func execute(_ spec: ViewSpec, on store: any TaskStorePort) async throws -> ViewSnapshot {
        let compiled = try compile(spec)
        return try await execute(compiled, spec: spec, on: store)
    }

    public static func execute(
        _ compiled: CompiledViewQuery,
        spec: ViewSpec,
        on store: any TaskStorePort
    ) async throws -> ViewSnapshot {
        let grid = try await store.queryGrid(
            filter: compiled.filter,
            groupBy: compiled.groupBy,
            sortBy: compiled.sortBy
        )
        return ViewSnapshot(spec: spec, query: compiled, grid: grid)
    }
}
