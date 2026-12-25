import Foundation

/// Versioned schema DDL and idempotent migration runner for the derived SQLite index.
enum SchemaMigrations {
    static let currentVersion: Int64 = 4

    static func migrateIfNeeded(connection: SQLiteConnection) throws {
        let existingVersion = try connection.querySingleInt64("PRAGMA user_version;")
        if existingVersion >= currentVersion {
            return
        }

        try connection.inTransaction("EXCLUSIVE") {
            if existingVersion < 1 {
                try applyV1(connection: connection)
            }
            if existingVersion < 2 {
                try applyV2PathC(connection: connection)
            }
            if existingVersion < 3 {
                try applyV3Vault(connection: connection)
            }
            if existingVersion < 4 {
                try applyV4Management(connection: connection)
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

    private static func applyV3Vault(connection: SQLiteConnection) throws {
        try connection.execute(
            """
            CREATE TABLE IF NOT EXISTS vault_mounts (
                mount_id TEXT PRIMARY KEY NOT NULL,
                vault_id TEXT NOT NULL DEFAULT '',
                name TEXT NOT NULL DEFAULT '',
                root_path TEXT NOT NULL,
                is_primary INTEGER NOT NULL DEFAULT 0,
                is_read_only INTEGER NOT NULL DEFAULT 0,
                is_icloud_backed INTEGER NOT NULL DEFAULT 0,
                bookmark_key TEXT,
                updated_at REAL NOT NULL DEFAULT 0
            );

            CREATE TABLE IF NOT EXISTS ignored_files_cache (
                absolute_path TEXT PRIMARY KEY NOT NULL,
                mount_id TEXT NOT NULL DEFAULT '',
                file_mtime REAL NOT NULL DEFAULT 0,
                file_size INTEGER NOT NULL DEFAULT 0,
                updated_at REAL NOT NULL DEFAULT 0
            );
            """
        )

        let projectCols = [
            "ALTER TABLE projects ADD COLUMN project_id TEXT;",
            "ALTER TABLE projects ADD COLUMN parent_project_id TEXT;",
            "ALTER TABLE projects ADD COLUMN mount_id TEXT;",
            "ALTER TABLE projects ADD COLUMN record_kind TEXT NOT NULL DEFAULT 'task';",
        ]
        for sql in projectCols { try? connection.execute(sql) }

        let taskCols = [
            "ALTER TABLE tasks ADD COLUMN project_id TEXT;",
            "ALTER TABLE tasks ADD COLUMN parent_project_id TEXT;",
            "ALTER TABLE tasks ADD COLUMN mount_id TEXT;",
            "ALTER TABLE tasks ADD COLUMN record_kind TEXT NOT NULL DEFAULT 'task';",
        ]
        for sql in taskCols { try? connection.execute(sql) }

        try connection.execute(
            """
            CREATE INDEX IF NOT EXISTS idx_vault_mounts_vault
                ON vault_mounts (vault_id, is_primary);
            CREATE INDEX IF NOT EXISTS idx_ignored_files_mount
                ON ignored_files_cache (mount_id);
            CREATE INDEX IF NOT EXISTS idx_projects_project_id
                ON projects (project_id);
            CREATE INDEX IF NOT EXISTS idx_projects_parent_project_id
                ON projects (parent_project_id, order_key);
            CREATE INDEX IF NOT EXISTS idx_projects_mount_kind
                ON projects (mount_id, record_kind);
            CREATE INDEX IF NOT EXISTS idx_tasks_record_kind_status
                ON tasks (record_kind, status, is_leaf, leaf_done, is_private);
            CREATE INDEX IF NOT EXISTS idx_tasks_mount_kind
                ON tasks (mount_id, record_kind, is_archived);
            CREATE INDEX IF NOT EXISTS idx_tasks_project_id
                ON tasks (project_id, record_kind, order_key);
            CREATE INDEX IF NOT EXISTS idx_tasks_parent_project_id
                ON tasks (parent_project_id, order_key);
            """
        )
    }

    private static func applyV2PathC(connection: SQLiteConnection) throws {
        let projectCols = [
            "ALTER TABLE projects ADD COLUMN parent_path TEXT;",
            "ALTER TABLE projects ADD COLUMN depth INTEGER NOT NULL DEFAULT 0;",
            "ALTER TABLE projects ADD COLUMN order_key TEXT NOT NULL DEFAULT 'a0';",
            "ALTER TABLE projects ADD COLUMN has_meta_file INTEGER NOT NULL DEFAULT 1;",
            "ALTER TABLE projects ADD COLUMN meta_mtime REAL NOT NULL DEFAULT 0;",
            "ALTER TABLE projects ADD COLUMN status TEXT NOT NULL DEFAULT 'active';",
            "ALTER TABLE projects ADD COLUMN icon TEXT;",
        ]
        for sql in projectCols { try? connection.execute(sql) }

        let taskCols = [
            "ALTER TABLE tasks ADD COLUMN file_path TEXT NOT NULL DEFAULT '';",
            "ALTER TABLE tasks ADD COLUMN root_anchor_id TEXT;",
            "ALTER TABLE tasks ADD COLUMN tree_depth INTEGER NOT NULL DEFAULT 0;",
            "ALTER TABLE tasks ADD COLUMN tree_path TEXT NOT NULL DEFAULT '';",
            "ALTER TABLE tasks ADD COLUMN order_key TEXT NOT NULL DEFAULT '1000';",
            "ALTER TABLE tasks ADD COLUMN body_markdown TEXT NOT NULL DEFAULT '';",
            "ALTER TABLE tasks ADD COLUMN archived_from TEXT;",
            "ALTER TABLE tasks ADD COLUMN is_archived INTEGER NOT NULL DEFAULT 0;",
            "ALTER TABLE tasks ADD COLUMN file_mtime REAL NOT NULL DEFAULT 0;",
            "ALTER TABLE tasks ADD COLUMN content_hash TEXT NOT NULL DEFAULT '';",
        ]
        for sql in taskCols { try? connection.execute(sql) }

        try connection.execute(
            """
            CREATE INDEX IF NOT EXISTS idx_projects_parent
                ON projects (parent_path, order_key);
            CREATE INDEX IF NOT EXISTS idx_tasks_tree_path
                ON tasks (project_path, tree_path, order_key);
            CREATE INDEX IF NOT EXISTS idx_tasks_parent
                ON tasks (parent_anchor_id, order_key);
            CREATE INDEX IF NOT EXISTS idx_tasks_file_path
                ON tasks (file_path);
            CREATE INDEX IF NOT EXISTS idx_tasks_archived
                ON tasks (is_archived, project_path);
            """
        )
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
