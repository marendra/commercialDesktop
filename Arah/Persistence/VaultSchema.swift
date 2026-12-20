import Foundation

enum VaultSchemaError: LocalizedError, Sendable {
    case unsupportedNewerVersion(Int64)
    case unexpectedFormatIdentifier(String)
    case unexpectedSchemaObject(name: String, type: String)
    case missingRequiredTable(String)
    case missingRequiredColumn(table: String, column: String)
    case backupCountMismatch(table: String, expected: Int64, actual: Int64)

    var errorDescription: String? {
        switch self {
        case .unsupportedNewerVersion(let v):
            return "This backup uses a newer schema version (\(v)) that this version of Arah cannot read."
        case .unexpectedFormatIdentifier(let id):
            return "This file is not a valid Arah backup (unexpected format marker '\(id)')."
        case .unexpectedSchemaObject(let name, let type):
            return "Rejected backup containing unexpected \(type) object '\(name)'."
        case .missingRequiredTable(let name):
            return "Backup is missing required table '\(name)'."
        case .missingRequiredColumn(let table, let col):
            return "Backup table '\(table)' is missing required column '\(col)'."
        case .backupCountMismatch(let table, let expected, let actual):
            return "Backup verification failed on '\(table)': expected \(expected) rows, found \(actual)."
        }
    }
}

enum VaultSchema {
    static let currentVersion: Int64 = 3

    static let expectedTables: [String: [String]] = [
        "vault_metadata": ["key", "value"],
        "goals": [
            "id", "parent_id", "level", "period_start", "period_end",
            "title", "purpose", "success_criterion", "state", "progress_mode",
            "manual_percent", "manual_current", "manual_target",
            "sort_order", "is_archived", "created_at", "updated_at"
        ],
        "series": [
            "id", "pattern", "weekday_mask", "start_day", "end_day",
            "goal_id", "title", "details", "start_minutes", "end_minutes",
            "skipped_days_json", "created_at", "updated_at"
        ],
        "tasks": [
            "id", "goal_id", "title", "details", "due_day", "planned_day",
            "start_minutes", "end_minutes", "state", "completed_at",
            "is_priority", "recurrence_id", "original_occurrence_day",
            "is_skipped", "sort_order", "created_at", "updated_at"
        ],
        "entries": [
            "id", "local_day", "type", "body", "created_at", "updated_at"
        ],
        "entry_goals": ["entry_id", "goal_id"],
        "library_notes": [
            "id", "title", "category", "body", "is_pinned", "created_at", "updated_at"
        ],
        "entry_references": ["entry_id", "library_note_id"],
        "library_note_goals": ["library_note_id", "goal_id"],
        "linked_files": [
            "id", "target_type", "target_id", "display_name", "last_known_path",
            "bookmark_data", "note", "created_at", "updated_at"
        ],
        "events": [
            "id", "occurred_at", "event_day", "entity_type", "entity_id",
            "action", "before_json", "after_json", "goal_path_snapshot"
        ],
        "preferences": ["key", "value"]
    ]

    /// Creates latest schema on a new database or migrates older versions cleanly in place.
    static func migrateIfNeeded(_ conn: SQLCipherConnection, createdAt: Date = Date()) throws {
        var current = try conn.userVersion()
        if current > currentVersion {
            throw VaultSchemaError.unsupportedNewerVersion(current)
        }
        if current == 0 {
            try applyV1(conn, createdAt: createdAt)
            current = 1
        }
        if current == 1 {
            try migrateV1ToV2(conn)
            current = 2
        }
        if current == 2 {
            try conn.transaction {
                try conn.executeScript("""
                    CREATE TABLE entry_references (
                        entry_id TEXT NOT NULL REFERENCES entries(id) ON DELETE CASCADE,
                        library_note_id TEXT NOT NULL REFERENCES library_notes(id) ON DELETE CASCADE,
                        PRIMARY KEY (entry_id, library_note_id)
                    );
                    CREATE INDEX idx_reference_entries ON entry_references(library_note_id);
                    UPDATE vault_metadata SET value = '3' WHERE key = 'schema_version';
                    """)
                try conn.setUserVersion(3)
            }
        }
    }

    static func migrateV1ToV2(_ conn: SQLCipherConnection) throws {
        try conn.transaction {
            try conn.executeScript("""
                CREATE TABLE IF NOT EXISTS library_notes (
                    id TEXT PRIMARY KEY,
                    title TEXT NOT NULL,
                    category TEXT NOT NULL DEFAULT 'General',
                    body TEXT NOT NULL DEFAULT '',
                    is_pinned INTEGER NOT NULL DEFAULT 0 CHECK(is_pinned IN (0,1)),
                    created_at TEXT NOT NULL,
                    updated_at TEXT NOT NULL
                );
                CREATE INDEX IF NOT EXISTS idx_library_notes_title ON library_notes(title);
                CREATE INDEX IF NOT EXISTS idx_library_notes_category ON library_notes(category);

                CREATE TABLE IF NOT EXISTS library_note_goals (
                    library_note_id TEXT NOT NULL REFERENCES library_notes(id) ON DELETE CASCADE,
                    goal_id TEXT NOT NULL REFERENCES goals(id),
                    PRIMARY KEY (library_note_id, goal_id)
                );
                CREATE INDEX IF NOT EXISTS idx_library_note_goals_goal ON library_note_goals(goal_id);

                -- Rebuild linked_files to allow 'library_note' in target_type CHECK constraint
                CREATE TABLE linked_files_v2 (
                    id TEXT PRIMARY KEY,
                    target_type TEXT NOT NULL CHECK(target_type IN ('goal','task','entry','library_note')),
                    target_id TEXT NOT NULL,
                    display_name TEXT NOT NULL,
                    last_known_path TEXT NOT NULL,
                    bookmark_data BLOB NOT NULL,
                    note TEXT NOT NULL DEFAULT '',
                    created_at TEXT NOT NULL,
                    updated_at TEXT NOT NULL
                );
                INSERT INTO linked_files_v2 (id, target_type, target_id, display_name, last_known_path, bookmark_data, note, created_at, updated_at)
                SELECT id, target_type, target_id, display_name, last_known_path, bookmark_data, note, created_at, updated_at FROM linked_files;
                DROP TABLE linked_files;
                ALTER TABLE linked_files_v2 RENAME TO linked_files;
                CREATE INDEX idx_linked_files_target ON linked_files(target_type, target_id);
                CREATE INDEX idx_linked_files_name ON linked_files(display_name);
                """)
            try conn.execute(
                "INSERT INTO vault_metadata (key, value) VALUES ('schema_version', '2') ON CONFLICT(key) DO UPDATE SET value = '2';"
            )
        }
        try conn.setUserVersion(2)
    }

    static func applyLatest(_ conn: SQLCipherConnection, createdAt: Date) throws {
        try migrateIfNeeded(conn, createdAt: createdAt)
    }

    static func applyV1(_ conn: SQLCipherConnection, createdAt: Date) throws {
        try conn.transaction {
            try conn.executeScript("""
                CREATE TABLE vault_metadata (
                    key TEXT PRIMARY KEY,
                    value TEXT NOT NULL
                );

                CREATE TABLE goals (
                    id TEXT PRIMARY KEY,
                    parent_id TEXT REFERENCES goals(id),
                    level TEXT NOT NULL CHECK(level IN ('vision','year','quarter','month','week')),
                    period_start TEXT,
                    period_end TEXT,
                    title TEXT NOT NULL,
                    purpose TEXT NOT NULL DEFAULT '',
                    success_criterion TEXT NOT NULL DEFAULT '',
                    state TEXT NOT NULL DEFAULT 'active' CHECK(state IN ('active','paused','completed')),
                    progress_mode TEXT NOT NULL DEFAULT 'manual_percent' CHECK(progress_mode IN ('manual_percent','manual_value','automatic')),
                    manual_percent REAL NOT NULL DEFAULT 0,
                    manual_current REAL NOT NULL DEFAULT 0,
                    manual_target REAL NOT NULL DEFAULT 1,
                    sort_order INTEGER NOT NULL DEFAULT 0,
                    is_archived INTEGER NOT NULL DEFAULT 0 CHECK(is_archived IN (0,1)),
                    created_at TEXT NOT NULL,
                    updated_at TEXT NOT NULL,
                    CHECK((period_start IS NULL) = (period_end IS NULL)),
                    CHECK(period_start IS NULL OR period_start <= period_end),
                    CHECK(manual_target > 0)
                );
                CREATE INDEX idx_goals_parent ON goals(parent_id);
                CREATE INDEX idx_goals_period ON goals(period_start, period_end);

                CREATE TABLE series (
                    id TEXT PRIMARY KEY,
                    pattern TEXT NOT NULL CHECK(pattern IN ('daily','weekdays','weekly')),
                    weekday_mask INTEGER NOT NULL DEFAULT 0,
                    start_day TEXT NOT NULL,
                    end_day TEXT,
                    goal_id TEXT REFERENCES goals(id),
                    title TEXT NOT NULL,
                    details TEXT NOT NULL DEFAULT '',
                    start_minutes INTEGER,
                    end_minutes INTEGER,
                    skipped_days_json TEXT NOT NULL DEFAULT '[]',
                    created_at TEXT NOT NULL,
                    updated_at TEXT NOT NULL,
                    CHECK((start_minutes IS NULL) = (end_minutes IS NULL)),
                    CHECK(start_minutes IS NULL OR (start_minutes >= 0 AND end_minutes <= 1440 AND end_minutes > start_minutes)),
                    CHECK(end_day IS NULL OR start_day <= end_day)
                );

                CREATE TABLE tasks (
                    id TEXT PRIMARY KEY,
                    goal_id TEXT REFERENCES goals(id),
                    title TEXT NOT NULL,
                    details TEXT NOT NULL DEFAULT '',
                    due_day TEXT,
                    planned_day TEXT,
                    start_minutes INTEGER,
                    end_minutes INTEGER,
                    state TEXT NOT NULL DEFAULT 'open' CHECK(state IN ('open','done','canceled')),
                    completed_at TEXT,
                    is_priority INTEGER NOT NULL DEFAULT 0 CHECK(is_priority IN (0,1)),
                    recurrence_id TEXT REFERENCES series(id),
                    original_occurrence_day TEXT,
                    is_skipped INTEGER NOT NULL DEFAULT 0 CHECK(is_skipped IN (0,1)),
                    sort_order INTEGER NOT NULL DEFAULT 0,
                    created_at TEXT NOT NULL,
                    updated_at TEXT NOT NULL,
                    CHECK((start_minutes IS NULL) = (end_minutes IS NULL)),
                    CHECK(start_minutes IS NULL OR (planned_day IS NOT NULL AND start_minutes >= 0 AND end_minutes <= 1440 AND end_minutes > start_minutes))
                );
                CREATE INDEX idx_tasks_goal ON tasks(goal_id);
                CREATE INDEX idx_tasks_planned ON tasks(planned_day);
                CREATE INDEX idx_tasks_due ON tasks(due_day);
                CREATE INDEX idx_tasks_completed ON tasks(completed_at);
                CREATE UNIQUE INDEX idx_tasks_recurrence_unique
                    ON tasks(recurrence_id, original_occurrence_day)
                    WHERE recurrence_id IS NOT NULL AND original_occurrence_day IS NOT NULL;

                CREATE TABLE entries (
                    id TEXT PRIMARY KEY,
                    local_day TEXT NOT NULL,
                    type TEXT NOT NULL CHECK(type IN (
                        'morning_achieved','morning_priority','morning_blocker',
                        'observation','decision','achievement','blocker',
                        'weekly_reflection','weekly_next_steps',
                        'yearly_reflection','yearly_next_steps'
                    )),
                    body TEXT NOT NULL,
                    created_at TEXT NOT NULL,
                    updated_at TEXT NOT NULL
                );
                CREATE INDEX idx_entries_day ON entries(local_day);
                CREATE UNIQUE INDEX idx_entries_unique_morning_review
                    ON entries(local_day, type)
                    WHERE type IN (
                        'morning_achieved','morning_priority','morning_blocker',
                        'weekly_reflection','weekly_next_steps',
                        'yearly_reflection','yearly_next_steps'
                    );

                CREATE TABLE entry_goals (
                    entry_id TEXT NOT NULL REFERENCES entries(id) ON DELETE CASCADE,
                    goal_id TEXT NOT NULL REFERENCES goals(id),
                    PRIMARY KEY (entry_id, goal_id)
                );
                CREATE INDEX idx_entry_goals_goal ON entry_goals(goal_id);

                CREATE TABLE linked_files (
                    id TEXT PRIMARY KEY,
                    target_type TEXT NOT NULL CHECK(target_type IN ('goal','task','entry')),
                    target_id TEXT NOT NULL,
                    display_name TEXT NOT NULL,
                    last_known_path TEXT NOT NULL,
                    bookmark_data BLOB NOT NULL,
                    note TEXT NOT NULL DEFAULT '',
                    created_at TEXT NOT NULL,
                    updated_at TEXT NOT NULL
                );
                CREATE INDEX idx_linked_files_target ON linked_files(target_type, target_id);
                CREATE INDEX idx_linked_files_name ON linked_files(display_name);

                CREATE TABLE events (
                    id TEXT PRIMARY KEY,
                    occurred_at TEXT NOT NULL,
                    event_day TEXT NOT NULL,
                    entity_type TEXT NOT NULL,
                    entity_id TEXT NOT NULL,
                    action TEXT NOT NULL,
                    before_json TEXT NOT NULL DEFAULT '{}',
                    after_json TEXT NOT NULL DEFAULT '{}',
                    goal_path_snapshot TEXT NOT NULL DEFAULT ''
                );
                CREATE INDEX idx_events_day ON events(event_day);
                CREATE INDEX idx_events_entity ON events(entity_id);
                CREATE INDEX idx_events_occurred ON events(occurred_at);

                CREATE TABLE preferences (
                    key TEXT PRIMARY KEY,
                    value TEXT NOT NULL
                );
                """)

            let nowText = UTCInstantCoder.encode(createdAt)
            try conn.execute("INSERT INTO vault_metadata (key, value) VALUES (?, ?);", bindings: [.text("format_id"), .text(VaultMetadata.currentFormatIdentifier)])
            try conn.execute("INSERT INTO vault_metadata (key, value) VALUES (?, ?);", bindings: [.text("schema_version"), .text("1")])
            try conn.execute("INSERT INTO vault_metadata (key, value) VALUES (?, ?);", bindings: [.text("created_at"), .text(nowText)])
            try conn.execute("INSERT INTO vault_metadata (key, value) VALUES (?, ?);", bindings: [.text("planning_timezone"), .text(PlanningCalendar.timeZoneIdentifier)])
        }
        try conn.setUserVersion(1)
    }

    /// Validates an untrusted database (e.g. backup opened read-only) for executable objects,
    /// format marker, supported schema version, required tables, and required columns.
    static func validateUntrustedDatabase(_ conn: SQLCipherConnection) throws -> VaultMetadata {
        let version = try conn.userVersion()
        var requiredTables = expectedTables
        if version < 3 { requiredTables.removeValue(forKey: "entry_references") }
        // Reject triggers, views, and unexpected virtual tables.
        let objects = try conn.query("SELECT type, name, sql FROM sqlite_master WHERE name NOT LIKE 'sqlite_%';")
        for row in objects {
            guard case .text(let objType) = row[0],
                  case .text(let name) = row[1]
            else { continue }
            if objType == "trigger" || objType == "view" {
                throw VaultSchemaError.unexpectedSchemaObject(name: name, type: objType)
            }
            if objType == "table" {
                if case .text(let createSQL) = row[2], createSQL.uppercased().contains("VIRTUAL TABLE") {
                    throw VaultSchemaError.unexpectedSchemaObject(name: name, type: "virtual table")
                }
                if requiredTables[name] == nil {
                    throw VaultSchemaError.unexpectedSchemaObject(name: name, type: "unexpected table")
                }
            }
        }

        // Verify all expected tables and columns exist.
        for (table, requiredColumns) in requiredTables {
            let exists = try conn.querySingleInt64(
                "SELECT count(*) FROM sqlite_master WHERE type = 'table' AND name = ?;",
                bindings: [.text(table)]
            ) ?? 0
            guard exists == 1 else {
                throw VaultSchemaError.missingRequiredTable(table)
            }
            let pragmaRows = try conn.query("PRAGMA table_info(\(table));")
            let actualColumns = Set(pragmaRows.compactMap { row -> String? in
                guard row.count > 1, case .text(let col) = row[1] else { return nil }
                return col
            })
            for col in requiredColumns {
                guard actualColumns.contains(col) else {
                    throw VaultSchemaError.missingRequiredColumn(table: table, column: col)
                }
            }
        }

        if version > currentVersion {
            throw VaultSchemaError.unsupportedNewerVersion(version)
        }

        let formatID = try conn.querySingleString("SELECT value FROM vault_metadata WHERE key = 'format_id';") ?? ""
        guard formatID == VaultMetadata.currentFormatIdentifier else {
            throw VaultSchemaError.unexpectedFormatIdentifier(formatID)
        }

        let createdRaw = try conn.querySingleString("SELECT value FROM vault_metadata WHERE key = 'created_at';") ?? ""
        let createdAt = UTCInstantCoder.decode(createdRaw) ?? Date()
        let zone = try conn.querySingleString("SELECT value FROM vault_metadata WHERE key = 'planning_timezone';") ?? PlanningCalendar.timeZoneIdentifier

        return VaultMetadata(
            formatIdentifier: formatID,
            schemaVersion: version,
            createdAt: createdAt,
            planningTimeZone: zone
        )
    }

    static func escapeLikePattern(_ literal: String) -> String {
        literal
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
    }
}
