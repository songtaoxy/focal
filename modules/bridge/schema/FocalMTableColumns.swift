import Foundation
import MTableKernel

/// Stable column identifiers for Focal's primary `tasks`, `tbl_projects`, `tbl_analytics`, and `tbl_contacts` tables.
public enum FocalMTableColumns {
    public static let uid = ColumnID("col_uid")
    public static let code = ColumnID("col_code")
    public static let kind = ColumnID("col_kind")
    public static let taskType = ColumnID("col_task_type")
    public static let subtype = ColumnID("col_subtype")
    public static let title = ColumnID("col_title")
    public static let parentID = ColumnID("parent_id")
    public static let projectRef = ColumnID("col_project_ref")
    public static let milestone = ColumnID("col_milestone")
    public static let section = ColumnID("col_section")
    public static let status = ColumnID("col_status")
    public static let priority = ColumnID("col_priority")
    public static let progress = ColumnID("col_progress")
    public static let progressMode = ColumnID("col_progress_mode")
    public static let weight = ColumnID("col_weight")
    public static let owner = ColumnID("col_owner")
    public static let members = ColumnID("col_members")
    public static let reporter = ColumnID("col_reporter")
    public static let reviewer = ColumnID("col_reviewer")
    public static let watchers = ColumnID("col_watchers")
    public static let start = ColumnID("col_start")
    public static let due = ColumnID("col_due")
    public static let sched = ColumnID("col_sched")
    public static let actualStart = ColumnID("col_actual_start")
    public static let doneAt = ColumnID("col_done_at")
    public static let remind = ColumnID("col_remind")
    public static let rec = ColumnID("col_rec")
    public static let estMin = ColumnID("col_est_min")
    public static let actMin = ColumnID("col_act_min")
    public static let remMin = ColumnID("col_rem_min")
    public static let summary = ColumnID("col_summary")
    public static let remark = ColumnID("col_remark")
    public static let tags = ColumnID("col_tags")
    public static let dependsOn = ColumnID("col_depends_on")
    public static let risk = ColumnID("col_risk")
    public static let blockedReason = ColumnID("col_blocked_reason")
    public static let source = ColumnID("col_source")
    public static let externalRef = ColumnID("col_external_ref")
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

    public static let contactUID = ColumnID("col_contact_uid")
    public static let contactName = ColumnID("col_contact_name")
    public static let contactHandle = ColumnID("col_contact_handle")
    public static let contactRole = ColumnID("col_contact_role")
    public static let contactDept = ColumnID("col_contact_dept")
    public static let contactPhone = ColumnID("col_contact_phone")
    public static let contactEmail = ColumnID("col_contact_email")
    public static let contactStatus = ColumnID("col_contact_status")
    public static let contactRemark = ColumnID("col_contact_remark")

    public static let peopleSingleColumns: Set<ColumnID> = [owner, reporter, reviewer]
    public static let peopleMultiColumns: Set<ColumnID> = [members, watchers]

    public static let lightListOrder: [ColumnID] = [
        status, title, sched, due, priority, sourceMD
    ]

    public static let projectEngineeringOrder: [ColumnID] = [
        uid, code, kind, taskType, subtype, title,
        parentID, projectRef, milestone, section,
        status, priority, progress, progressMode, weight,
        owner, members, reporter, reviewer, watchers,
        start, due, sched, actualStart, doneAt, remind, rec,
        estMin, actMin, remMin,
        summary, remark, tags, dependsOn, risk, blockedReason,
        source, externalRef, sourceMD, artifactPath, phone, email, geo, isPrivate
    ]
}
