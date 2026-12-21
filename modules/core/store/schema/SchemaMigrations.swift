import Foundation

/// Versioned schema DDL and idempotent migration runner for the derived SQLite index.
enum SchemaMigrations {
    static let currentVersion: Int64 = 1

    static func migrateIfNeeded(connection: SQLiteConnection) throws {
        let existingVersion = try connection.querySingleInt64("PRAGMA user_version;")
        if existingVersion >= currentVersion {
            return
        }

        try connection.inTransaction("EXCLUSIVE") {
            if existingVersion < 1 {
                try applyV1(connection: connection)
            }
            try connection.execute("PRAGMA user_version = \(currentVersion);")
            try connection.execute(
                """
                INSERT OR REPLACE INTO schema_meta (key, value)
                VALUES ('schema_version', '\(currentVersion)');
                """
            )
        }
    }

    private static func applyV1(connection: SQLiteConnection) throws {
        try connection.execute(
            """
            CREATE TABLE IF NOT EXISTS schema_meta (
                key TEXT PRIMARY KEY NOT NULL,
                value TEXT NOT NULL
            );

            CREATE TABLE IF NOT EXISTS projects (
                project_path TEXT PRIMARY KEY NOT NULL,
                area TEXT NOT NULL,
                slug TEXT NOT NULL,
                title TEXT NOT NULL,
                frontmatter_json TEXT NOT NULL DEFAULT '',
                raw_frontmatter TEXT NOT NULL DEFAULT '',
                line_ending TEXT NOT NULL DEFAULT 'lf',
                file_mtime REAL NOT NULL,
                content_hash TEXT NOT NULL,
                line_count INTEGER NOT NULL DEFAULT 0
            );

            CREATE TABLE IF NOT EXISTS tasks (
                anchor_id TEXT PRIMARY KEY NOT NULL,
                project_path TEXT NOT NULL,
                section TEXT NOT NULL DEFAULT '',
                line_number INTEGER NOT NULL,
                indent_level INTEGER NOT NULL DEFAULT 0,
                parent_anchor_id TEXT,
                is_leaf INTEGER NOT NULL DEFAULT 1,
                leaf_done INTEGER NOT NULL DEFAULT 0,
                leaf_est INTEGER NOT NULL DEFAULT 0,
                leaf_act INTEGER NOT NULL DEFAULT 0,
                status TEXT NOT NULL,
                title TEXT NOT NULL,
                notes_json TEXT NOT NULL DEFAULT '',
                priority TEXT,
                priority_rank INTEGER NOT NULL DEFAULT 99,
                tags_text TEXT NOT NULL DEFAULT '',
                is_private INTEGER NOT NULL DEFAULT 0,
                due TEXT,
                scheduled TEXT,
                done TEXT,
                remind TEXT,
                est_minutes INTEGER,
                act_minutes INTEGER,
                recurrence TEXT,
                custom_cols_json TEXT NOT NULL DEFAULT '',
                raw_line TEXT NOT NULL DEFAULT '',
                FOREIGN KEY (project_path) REFERENCES projects(project_path) ON DELETE CASCADE
            );

            CREATE TABLE IF NOT EXISTS task_meta (
                anchor_id TEXT NOT NULL,
                project_path TEXT NOT NULL,
                meta_kind TEXT NOT NULL,
                meta_key TEXT NOT NULL,
                meta_value TEXT NOT NULL,
                PRIMARY KEY (anchor_id, meta_kind, meta_key, meta_value),
                FOREIGN KEY (project_path) REFERENCES projects(project_path) ON DELETE CASCADE
            );

            CREATE VIRTUAL TABLE IF NOT EXISTS task_fts USING fts5(
                anchor_id UNINDEXED,
                project_path UNINDEXED,
                title_indexed,
                notes_indexed,
                tags_indexed,
                tokenize = 'unicode61 remove_diacritics 2'
            );

            CREATE INDEX IF NOT EXISTS idx_tasks_project_line
                ON tasks (project_path, line_number);

            CREATE INDEX IF NOT EXISTS idx_tasks_rollup_status
                ON tasks (status, is_leaf, leaf_done, leaf_est, leaf_act, is_private);

            CREATE INDEX IF NOT EXISTS idx_tasks_rollup_priority
                ON tasks (priority_rank, is_leaf, leaf_done, leaf_est, leaf_act, is_private);

            CREATE INDEX IF NOT EXISTS idx_tasks_rollup_project
                ON tasks (project_path, is_leaf, leaf_done, leaf_est, leaf_act, is_private);

            CREATE INDEX IF NOT EXISTS idx_tasks_rollup_section
                ON tasks (section, is_leaf, leaf_done, leaf_est, leaf_act, is_private);

            CREATE INDEX IF NOT EXISTS idx_tasks_private_rollup
                ON tasks (is_private, is_leaf, leaf_done, leaf_est, leaf_act);

            CREATE INDEX IF NOT EXISTS idx_tasks_due
                ON tasks (due, line_number);

            CREATE INDEX IF NOT EXISTS idx_task_meta_lookup
                ON task_meta (meta_kind, meta_key, meta_value, anchor_id);

            CREATE INDEX IF NOT EXISTS idx_task_meta_project
                ON task_meta (project_path);
            """
        )
    }
}
