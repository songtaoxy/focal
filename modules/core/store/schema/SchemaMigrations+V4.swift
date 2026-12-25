import Foundation

extension SchemaMigrations {
    /// Adds native YAML v2 management columns and weighted-rollup covering indexes to `tasks`.
    static func applyV4Management(connection: SQLiteConnection) throws {
        let taskCols = [
            "ALTER TABLE tasks ADD COLUMN code TEXT;",
            "ALTER TABLE tasks ADD COLUMN task_type TEXT;",
            "ALTER TABLE tasks ADD COLUMN task_subtype TEXT;",
            "ALTER TABLE tasks ADD COLUMN owner TEXT;",
            "ALTER TABLE tasks ADD COLUMN progress INTEGER;",
            "ALTER TABLE tasks ADD COLUMN progress_mode TEXT;",
            "ALTER TABLE tasks ADD COLUMN weight REAL;",
            "ALTER TABLE tasks ADD COLUMN start_date TEXT;",
            "ALTER TABLE tasks ADD COLUMN actual_start TEXT;",
            "ALTER TABLE tasks ADD COLUMN rem_minutes INTEGER;",
            "ALTER TABLE tasks ADD COLUMN milestone TEXT;",
            "ALTER TABLE tasks ADD COLUMN summary TEXT;",
            "ALTER TABLE tasks ADD COLUMN remark TEXT;",
            "ALTER TABLE tasks ADD COLUMN blocked_reason TEXT;",
            "ALTER TABLE tasks ADD COLUMN risk TEXT;",
            "ALTER TABLE tasks ADD COLUMN source TEXT;",
            "ALTER TABLE tasks ADD COLUMN external_ref TEXT;",
            "ALTER TABLE tasks ADD COLUMN management_json TEXT NOT NULL DEFAULT '';",
        ]
        for sql in taskCols { try? connection.execute(sql) }

        try connection.execute(
            """
            CREATE INDEX IF NOT EXISTS idx_tasks_code
                ON tasks (code);
            CREATE INDEX IF NOT EXISTS idx_tasks_rollup_owner
                ON tasks (owner, is_leaf, status, progress, weight, is_private);
            CREATE INDEX IF NOT EXISTS idx_tasks_rollup_type
                ON tasks (task_type, is_leaf, status, progress, weight, is_private);
            CREATE INDEX IF NOT EXISTS idx_tasks_rollup_milestone
                ON tasks (milestone, is_leaf, status, progress, weight, is_private);
            CREATE INDEX IF NOT EXISTS idx_tasks_weighted_rollup
                ON tasks (record_kind, is_private, is_leaf, status, progress, weight, leaf_done, leaf_est, leaf_act);
            CREATE INDEX IF NOT EXISTS idx_tasks_project_weighted
                ON tasks (project_path, record_kind, is_private, is_leaf, status, progress, weight, leaf_done, leaf_est, leaf_act);
            """
        )
    }
}
