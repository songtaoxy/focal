import Foundation
import MTableKernel

/// Stable table, dataset, view, and column identifiers for `focal.mtable`.
public enum FocalMTableIdentifiers {
    public static let packageDirectoryName = "focal.mtable"
    public static let defaultAppIdentifier = "com.focal.app"

    public static let primaryTableID = PackageMultiTableCatalog.primaryTableID
    public static let projectsTableID = "tbl_projects"
    public static let analyticsTableID = "tbl_analytics"

    public static let tasksDatasetID = DatasetID("ds_focal_tasks")
    public static let projectsDatasetID = DatasetID("ds_focal_projects")
    public static let analyticsDatasetID = DatasetID("ds_focal_analytics")

    public static let lightListViewID = ViewID("view_light_list")
    public static let projectEngineeringViewID = ViewID("view_project_eng")
}

/// Stable column identifiers for Focal's primary `tasks`, `tbl_projects`, and `tbl_analytics` tables.
public enum FocalMTableColumns {
    public static let uid = ColumnID("col_uid")
    public static let kind = ColumnID("col_kind")
    public static let title = ColumnID("col_title")
    public static let parentID = ColumnID("parent_id")
    public static let projectRef = ColumnID("col_project_ref")
    public static let status = ColumnID("col_status")
    public static let priority = ColumnID("col_priority")
    public static let progress = ColumnID("col_progress")
    public static let weight = ColumnID("col_weight")
    public static let start = ColumnID("col_start")
    public static let due = ColumnID("col_due")
    public static let sched = ColumnID("col_sched")
    public static let doneAt = ColumnID("col_done_at")
    public static let estMin = ColumnID("col_est_min")
    public static let actMin = ColumnID("col_act_min")
    public static let sourceMD = ColumnID("col_source_md")
    public static let artifactPath = ColumnID("col_artifact_path")
    public static let phone = ColumnID("col_phone")
    public static let email = ColumnID("col_email")
    public static let geo = ColumnID("col_geo")
    public static let isPrivate = ColumnID("col_private")

    public static let projectUID = ColumnID("col_proj_uid")
    public static let projectTitle = ColumnID("col_proj_title")
    public static let projectPath = ColumnID("col_proj_path")
    public static let projectStatus = ColumnID("col_proj_status")
    public static let projectUpdated = ColumnID("col_proj_updated")

    public static let statKey = ColumnID("col_stat_key")
    public static let statScope = ColumnID("col_stat_scope")
    public static let statMetric = ColumnID("col_stat_metric")
    public static let statValue = ColumnID("col_stat_value")
    public static let statPayload = ColumnID("col_stat_payload")
    public static let statUpdated = ColumnID("col_stat_updated")

    public static let lightListOrder: [ColumnID] = [
        status, title, sched, due, priority, sourceMD
    ]

    public static let projectEngineeringOrder: [ColumnID] = [
        uid, kind, title, parentID, projectRef, status, priority,
        progress, weight, start, due, sched, doneAt, estMin, actMin,
        sourceMD, artifactPath, phone, email, geo, isPrivate
    ]
}

/// Output returned after initializing or opening `focal.mtable`.
public struct FocalMTableBootstrapResult: Sendable {
    public let packageURL: URL
    public let didCreate: Bool
    public let catalog: PackageMultiTableCatalog
    public let primaryStore: PackageStore
    public let graphCacheDatabaseURL: URL
    public let bookmarkDatabaseURL: URL

    public init(packageURL: URL, didCreate: Bool, catalog: PackageMultiTableCatalog, primaryStore: PackageStore, graphCacheDatabaseURL: URL, bookmarkDatabaseURL: URL) {
        self.packageURL = packageURL
        self.didCreate = didCreate
        self.catalog = catalog
        self.primaryStore = primaryStore
        self.graphCacheDatabaseURL = graphCacheDatabaseURL
        self.bookmarkDatabaseURL = bookmarkDatabaseURL
    }
}

/// Idempotent schema bootstrapper for `focal.mtable` multi-table vault packages.
public enum FocalMTableSchemaBootstrap {
    public static let tasksSchema = TableSchema(columns: [
        ColumnDefinition(id: FocalMTableColumns.uid, name: "唯一ID", typeID: ExtendedFieldTypeID.uniqueID.fieldTypeID, isReadOnly: true),
        ColumnDefinition(id: FocalMTableColumns.kind, name: "类型", typeID: .singleSelect, options: [
            SelectOption(id: "task", label: "task", color: .sky),
            SelectOption(id: "clip", label: "clip", color: .teal),
            SelectOption(id: "task+clip", label: "task+clip", color: .purple)
        ]),
        ColumnDefinition(id: FocalMTableColumns.title, name: "标题", typeID: .text, isPrimary: true),
        ColumnDefinition(id: FocalMTableColumns.parentID, name: "父任务", typeID: .text),
        ColumnDefinition(id: FocalMTableColumns.projectRef, name: "归属项目", typeID: .reference)
            .withReferenceConfig(tableID: FocalMTableIdentifiers.projectsTableID, titleColumnID: FocalMTableColumns.projectTitle),
        ColumnDefinition(id: FocalMTableColumns.status, name: "状态", typeID: .singleSelect, options: [
            SelectOption(id: "todo", label: "todo", color: .slate),
            SelectOption(id: "doing", label: "doing", color: .sky),
            SelectOption(id: "blocked", label: "blocked", color: .amber),
            SelectOption(id: "done", label: "done", color: .emerald),
            SelectOption(id: "canceled", label: "canceled", color: .rose)
        ]),
        ColumnDefinition(id: FocalMTableColumns.priority, name: "优先级", typeID: .singleSelect, options: [
            SelectOption(id: "p0", label: "p0", color: .rose),
            SelectOption(id: "p1", label: "p1", color: .coral),
            SelectOption(id: "p2", label: "p2", color: .amber),
            SelectOption(id: "p3", label: "p3", color: .slate)
        ]),
        ColumnDefinition(id: FocalMTableColumns.progress, name: "进度", typeID: ExtendedFieldTypeID.progress.fieldTypeID),
        ColumnDefinition(id: FocalMTableColumns.weight, name: "权重", typeID: .decimal),
        ColumnDefinition(id: FocalMTableColumns.start, name: "计划开始", typeID: .date),
        ColumnDefinition(id: FocalMTableColumns.due, name: "截止", typeID: .date),
        ColumnDefinition(id: FocalMTableColumns.sched, name: "排期", typeID: .date),
        ColumnDefinition(id: FocalMTableColumns.doneAt, name: "完成时间", typeID: ExtendedFieldTypeID.dateTime.fieldTypeID),
        ColumnDefinition(id: FocalMTableColumns.estMin, name: "预计分钟", typeID: ExtendedFieldTypeID.duration.fieldTypeID),
        ColumnDefinition(id: FocalMTableColumns.actMin, name: "实际分钟", typeID: ExtendedFieldTypeID.duration.fieldTypeID),
        ColumnDefinition(id: FocalMTableColumns.sourceMD, name: "原文", typeID: ExtendedFieldTypeID.filePath.fieldTypeID, unknownAttributes: ["mtable.filePath.allowedKind": "file", "mtable.filePath.extensions": "md"]),
        ColumnDefinition(id: FocalMTableColumns.artifactPath, name: "文件/目录", typeID: ExtendedFieldTypeID.filePath.fieldTypeID, unknownAttributes: ["mtable.filePath.allowedKind": "any"]),
        ColumnDefinition(id: FocalMTableColumns.phone, name: "手机号", typeID: ExtendedFieldTypeID.phone.fieldTypeID),
        ColumnDefinition(id: FocalMTableColumns.email, name: "邮箱", typeID: ExtendedFieldTypeID.email.fieldTypeID),
        ColumnDefinition(id: FocalMTableColumns.geo, name: "位置", typeID: ExtendedFieldTypeID.geoLocation.fieldTypeID),
        ColumnDefinition(id: FocalMTableColumns.isPrivate, name: "私密", typeID: .checkbox)
    ])

    public static let projectsSchema = TableSchema(columns: [
        ColumnDefinition(id: FocalMTableColumns.projectUID, name: "项目ID", typeID: ExtendedFieldTypeID.uniqueID.fieldTypeID, isReadOnly: true),
        ColumnDefinition(id: FocalMTableColumns.projectTitle, name: "项目名称", typeID: .text, isPrimary: true),
        ColumnDefinition(id: FocalMTableColumns.projectPath, name: "目录路径", typeID: ExtendedFieldTypeID.filePath.fieldTypeID),
        ColumnDefinition(id: FocalMTableColumns.projectStatus, name: "状态", typeID: .singleSelect, options: [
            SelectOption(id: "active", label: "active", color: .emerald),
            SelectOption(id: "paused", label: "paused", color: .amber),
            SelectOption(id: "archived", label: "archived", color: .slate)
        ]),
        ColumnDefinition(id: FocalMTableColumns.projectUpdated, name: "更新时间", typeID: ExtendedFieldTypeID.dateTime.fieldTypeID)
    ])

    public static let analyticsSchema = TableSchema(columns: [
        ColumnDefinition(id: FocalMTableColumns.statKey, name: "指标键", typeID: .text, isPrimary: true),
        ColumnDefinition(id: FocalMTableColumns.statScope, name: "作用域", typeID: .singleSelect, options: [
            SelectOption(id: "global", label: "global", color: .indigo),
            SelectOption(id: "project", label: "project", color: .sky),
            SelectOption(id: "task", label: "task", color: .teal)
        ]),
        ColumnDefinition(id: FocalMTableColumns.statMetric, name: "指标名", typeID: .text),
        ColumnDefinition(id: FocalMTableColumns.statValue, name: "数值", typeID: .decimal),
        ColumnDefinition(id: FocalMTableColumns.statPayload, name: "载荷JSON", typeID: .text),
        ColumnDefinition(id: FocalMTableColumns.statUpdated, name: "统计时间", typeID: ExtendedFieldTypeID.dateTime.fieldTypeID)
    ])

    public static let taskViewPresets: [TableViewConfig] = [
        TableViewConfig(id: FocalMTableIdentifiers.lightListViewID, datasetID: FocalMTableIdentifiers.tasksDatasetID, name: "轻量清单", kind: .grid, visibleColumnIDs: FocalMTableColumns.lightListOrder, columnOrder: FocalMTableColumns.projectEngineeringOrder, frozenColumnCount: 2),
        TableViewConfig(id: FocalMTableIdentifiers.projectEngineeringViewID, datasetID: FocalMTableIdentifiers.tasksDatasetID, name: "项目工程", kind: .grid, visibleColumnIDs: FocalMTableColumns.projectEngineeringOrder, columnOrder: FocalMTableColumns.projectEngineeringOrder, frozenColumnCount: 3)
    ]

    public static func defaultSidecarPolicy(appIdentifier: String = FocalMTableIdentifiers.defaultAppIdentifier) -> SidecarLocationPolicy {
        .forHost(appIdentifier: appIdentifier)
    }

    public static func packageURL(in vaultRootURL: URL) -> URL {
        vaultRootURL.standardizedFileURL.appendingPathComponent(FocalMTableIdentifiers.packageDirectoryName, isDirectory: true)
    }

    public static func bootstrap(
        vaultRootURL: URL,
        sidecarPolicy: SidecarLocationPolicy = FocalMTableSchemaBootstrap.defaultSidecarPolicy(),
        storagePolicy: StoragePolicyConfig = .default
    ) throws -> FocalMTableBootstrapResult {
        let pkgURL = packageURL(in: vaultRootURL)
        let manifestURL = pkgURL.appendingPathComponent("manifest.json")
        let fm = FileManager.default
        let didCreate: Bool
        let primaryStore: PackageStore

        if fm.fileExists(atPath: manifestURL.path) {
            didCreate = false
            primaryStore = try PackageStore.open(at: pkgURL, policy: storagePolicy)
        } else {
            didCreate = true
            try fm.createDirectory(at: vaultRootURL.standardizedFileURL, withIntermediateDirectories: true)
            primaryStore = try PackageStore.create(
                at: pkgURL,
                datasetID: FocalMTableIdentifiers.tasksDatasetID,
                schema: tasksSchema,
                rows: [],
                views: taskViewPresets,
                policy: storagePolicy
            )
            _ = try PackageMultiTableStore.addTable(
                title: "项目表", tableID: FocalMTableIdentifiers.projectsTableID, datasetID: FocalMTableIdentifiers.projectsDatasetID,
                schema: projectsSchema, rows: [],
                views: [TableViewConfig(id: ViewID("view_projects_grid"), datasetID: FocalMTableIdentifiers.projectsDatasetID, name: "全部项目", kind: .grid, visibleColumnIDs: projectsSchema.columns.map(\.id))],
                to: pkgURL, policy: storagePolicy
            )
            _ = try PackageMultiTableStore.addTable(
                title: "统计分析", tableID: FocalMTableIdentifiers.analyticsTableID, datasetID: FocalMTableIdentifiers.analyticsDatasetID,
                schema: analyticsSchema, rows: [],
                views: [TableViewConfig(id: ViewID("view_analytics_grid"), datasetID: FocalMTableIdentifiers.analyticsDatasetID, name: "统计结果", kind: .grid, visibleColumnIDs: analyticsSchema.columns.map(\.id))],
                to: pkgURL, policy: storagePolicy
            )
        }

        let catalog = try PackageMultiTableStore.loadCatalog(at: pkgURL, policy: storagePolicy)
        return FocalMTableBootstrapResult(
            packageURL: pkgURL,
            didCreate: didCreate,
            catalog: catalog,
            primaryStore: primaryStore,
            graphCacheDatabaseURL: sidecarPolicy.graphCacheDatabaseURL(for: pkgURL),
            bookmarkDatabaseURL: sidecarPolicy.bookmarkDatabaseURL()
        )
    }
}
