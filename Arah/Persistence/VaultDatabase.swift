import Foundation

struct VaultSnapshot: Sendable {
    var metadata: VaultMetadata
    var goals: [Goal]
    var tasks: [TaskItem]
    var series: [TaskSeries]
    var entries: [Entry]
    var libraryNotes: [LibraryNote]
    var entryReferences: [UUID: Set<UUID>]
    var linkedFiles: [LinkedFile]
    var events: [EventRecord]
    var preferences: AppPreferences
}

/// Serialized actor owning the single live `SQLCipherConnection` off the main actor.
/// All queries use bound parameters; all mutations write append-only `events` in the same transaction.
actor VaultDatabase {
    private var conn: SQLCipherConnection?
    private let calendar: PlanningCalendar
    private let clock: PlanningClock

    init(connection: SQLCipherConnection, calendar: PlanningCalendar = .shared, clock: PlanningClock = SystemClock()) {
        self.conn = connection
        self.calendar = calendar
        self.clock = clock
    }

    static func openOrCreate(
        url: URL,
        rawKey: SensitiveBytes,
        calendar: PlanningCalendar = .shared,
        clock: PlanningClock = SystemClock()
    ) throws -> VaultDatabase {
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let connection = try SQLCipherConnection.open(url: url, key: .rawKey(rawKey))
        do {
            try VaultSchema.migrateIfNeeded(connection, createdAt: clock.now)
            return VaultDatabase(connection: connection, calendar: calendar, clock: clock)
        } catch {
            connection.close()
            throw error
        }
    }

    static func openExisting(
        url: URL,
        rawKey: SensitiveBytes,
        calendar: PlanningCalendar = .shared,
        clock: PlanningClock = SystemClock()
    ) throws -> VaultDatabase {
        let connection = try SQLCipherConnection.open(url: url, key: .rawKey(rawKey), createIfMissing: false)
        do {
            try VaultSchema.migrateIfNeeded(connection, createdAt: clock.now)
            return VaultDatabase(connection: connection, calendar: calendar, clock: clock)
        } catch {
            connection.close()
            throw error
        }
    }

    func close() {
        conn?.close()
        conn = nil
    }

    func runtimeInfo() -> SQLCipherRuntimeInfo? {
        conn?.runtimeInfo
    }

    private func requireConn() throws -> SQLCipherConnection {
        guard let conn else { throw SQLCipherError.databaseClosed }
        return conn
    }

    // MARK: - Full Snapshot Load

    func loadSnapshot(generatingRecurrencesThrough horizonEnd: LocalDay) throws -> VaultSnapshot {
        let db = try requireConn()
        try generateMissingRecurrences(db: db, through: horizonEnd)

        let meta = try loadMetadata(db: db)
        let goals = try loadGoals(db: db)
        let tasks = try loadTasks(db: db)
        let series = try loadSeries(db: db)
        let entries = try loadEntries(db: db)
        let libraryNotes = try loadLibraryNotes(db: db)
        var references: [UUID: Set<UUID>] = [:]
        for row in try db.query("SELECT entry_id, library_note_id FROM entry_references;") {
            if case .text(let a) = row[0], case .text(let b) = row[1],
               let entry = UUID(uuidString: a), let note = UUID(uuidString: b) {
                references[entry, default: []].insert(note)
            }
        }
        let files = try loadLinkedFiles(db: db)
        let events = try loadEvents(db: db)
        let prefs = try loadPreferences(db: db)

        return VaultSnapshot(
            metadata: meta,
            goals: goals,
            tasks: tasks,
            series: series,
            entries: entries,
            libraryNotes: libraryNotes,
            entryReferences: references,
            linkedFiles: files,
            events: events,
            preferences: prefs
        )
    }

    private func loadMetadata(db: SQLCipherConnection) throws -> VaultMetadata {
        let rows = try db.query("SELECT key, value FROM vault_metadata;")
        var dict: [String: String] = [:]
        for row in rows {
            if case .text(let k) = row[0], case .text(let v) = row[1] {
                dict[k] = v
            }
        }
        return VaultMetadata(
            formatIdentifier: dict["format_id"] ?? VaultMetadata.currentFormatIdentifier,
            schemaVersion: Int64(dict["schema_version"] ?? "1") ?? 1,
            createdAt: dict["created_at"].flatMap(UTCInstantCoder.decode) ?? clock.now,
            planningTimeZone: dict["planning_timezone"] ?? PlanningCalendar.timeZoneIdentifier
        )
    }

    private func loadGoals(db: SQLCipherConnection) throws -> [Goal] {
        let rows = try db.query("""
            SELECT id, parent_id, level, period_start, period_end, title, purpose,
                   success_criterion, state, progress_mode, manual_percent,
                   manual_current, manual_target, sort_order, is_archived,
                   created_at, updated_at
            FROM goals
            ORDER BY sort_order ASC, created_at ASC;
            """)
        return rows.compactMap(Self.decodeGoal)
    }

    private func loadTasks(db: SQLCipherConnection) throws -> [TaskItem] {
        let rows = try db.query("""
            SELECT id, goal_id, title, details, due_day, planned_day,
                   start_minutes, end_minutes, state, completed_at, is_priority,
                   recurrence_id, original_occurrence_day, is_skipped, sort_order,
                   created_at, updated_at
            FROM tasks
            ORDER BY COALESCE(planned_day, '9999-12-31') ASC,
                     COALESCE(start_minutes, 9999) ASC,
                     sort_order ASC, created_at ASC;
            """)
        return rows.compactMap(Self.decodeTask)
    }

    private func loadSeries(db: SQLCipherConnection) throws -> [TaskSeries] {
        let rows = try db.query("""
            SELECT id, pattern, weekday_mask, start_day, end_day, goal_id,
                   title, details, start_minutes, end_minutes, skipped_days_json,
                   created_at, updated_at
            FROM series
            ORDER BY created_at ASC;
            """)
        return rows.compactMap(Self.decodeSeries)
    }

    private func loadEntries(db: SQLCipherConnection) throws -> [Entry] {
        let goalLinks = try db.query("SELECT entry_id, goal_id FROM entry_goals;")
        var linksMap: [UUID: [UUID]] = [:]
        for row in goalLinks {
            if case .text(let eid) = row[0], case .text(let gid) = row[1],
               let eUUID = UUID(uuidString: eid), let gUUID = UUID(uuidString: gid) {
                linksMap[eUUID, default: []].append(gUUID)
            }
        }

        let rows = try db.query("""
            SELECT id, local_day, type, body, created_at, updated_at
            FROM entries
            ORDER BY local_day DESC, updated_at DESC;
            """)
        return rows.compactMap { row -> Entry? in
            guard case .text(let idStr) = row[0], let id = UUID(uuidString: idStr),
                  case .text(let dayStr) = row[1], let day = LocalDay(parsing: dayStr),
                  case .text(let typeStr) = row[2], let type = EntryType(rawValue: typeStr),
                  case .text(let body) = row[3],
                  case .text(let cStr) = row[4], let createdAt = UTCInstantCoder.decode(cStr),
                  case .text(let uStr) = row[5], let updatedAt = UTCInstantCoder.decode(uStr)
            else { return nil }
            return Entry(
                id: id,
                localDay: day,
                type: type,
                body: body,
                goalIDs: (linksMap[id] ?? []).sorted { $0.uuidString < $1.uuidString },
                createdAt: createdAt,
                updatedAt: updatedAt
            )
        }
    }

    private func loadLibraryNotes(db: SQLCipherConnection) throws -> [LibraryNote] {
        let links = try db.query("SELECT library_note_id, goal_id FROM library_note_goals;")
        var linksMap: [UUID: [UUID]] = [:]
        for row in links {
            if case .text(let nid) = row[0], case .text(let gid) = row[1],
               let nUUID = UUID(uuidString: nid), let gUUID = UUID(uuidString: gid) {
                linksMap[nUUID, default: []].append(gUUID)
            }
        }

        let rows = try db.query("""
            SELECT id, title, category, body, is_pinned, created_at, updated_at
            FROM library_notes
            ORDER BY is_pinned DESC, updated_at DESC;
            """)
        return rows.compactMap { row -> LibraryNote? in
            guard case .text(let idStr) = row[0], let id = UUID(uuidString: idStr),
                  case .text(let title) = row[1],
                  case .text(let category) = row[2],
                  case .text(let body) = row[3],
                  case .integer(let pinned) = row[4],
                  case .text(let cStr) = row[5], let createdAt = UTCInstantCoder.decode(cStr),
                  case .text(let uStr) = row[6], let updatedAt = UTCInstantCoder.decode(uStr)
            else { return nil }
            return LibraryNote(
                id: id,
                title: title,
                category: category,
                body: body,
                isPinned: pinned != 0,
                goalIDs: (linksMap[id] ?? []).sorted { $0.uuidString < $1.uuidString },
                createdAt: createdAt,
                updatedAt: updatedAt
            )
        }
    }

    private func loadLinkedFiles(db: SQLCipherConnection) throws -> [LinkedFile] {
        let rows = try db.query("""
            SELECT id, target_type, target_id, display_name, last_known_path,
                   bookmark_data, note, created_at, updated_at
            FROM linked_files
            ORDER BY display_name ASC;
            """)
        return rows.compactMap { row -> LinkedFile? in
            guard case .text(let idStr) = row[0], let id = UUID(uuidString: idStr),
                  case .text(let ttStr) = row[1], let targetType = LinkedFileTargetType(rawValue: ttStr),
                  case .text(let tidStr) = row[2], let targetID = UUID(uuidString: tidStr),
                  case .text(let name) = row[3],
                  case .text(let path) = row[4],
                  case .blob(let bookmark) = row[5],
                  case .text(let note) = row[6],
                  case .text(let cStr) = row[7], let createdAt = UTCInstantCoder.decode(cStr),
                  case .text(let uStr) = row[8], let updatedAt = UTCInstantCoder.decode(uStr)
            else { return nil }
            return LinkedFile(
                id: id,
                targetType: targetType,
                targetID: targetID,
                displayName: name,
                lastKnownPath: path,
                bookmarkData: bookmark,
                note: note,
                createdAt: createdAt,
                updatedAt: updatedAt
            )
        }
    }

    private func loadEvents(db: SQLCipherConnection) throws -> [EventRecord] {
        let rows = try db.query("""
            SELECT id, occurred_at, event_day, entity_type, entity_id,
                   action, before_json, after_json, goal_path_snapshot
            FROM events
            ORDER BY occurred_at DESC;
            """)
        return rows.compactMap { row -> EventRecord? in
            guard case .text(let idStr) = row[0], let id = UUID(uuidString: idStr),
                  case .text(let oStr) = row[1], let occurredAt = UTCInstantCoder.decode(oStr),
                  case .text(let dStr) = row[2], let day = LocalDay(parsing: dStr),
                  case .text(let entityType) = row[3],
                  case .text(let eidStr) = row[4], let entityID = UUID(uuidString: eidStr),
                  case .text(let action) = row[5],
                  case .text(let beforeJSON) = row[6],
                  case .text(let afterJSON) = row[7],
                  case .text(let path) = row[8]
            else { return nil }
            return EventRecord(
                id: id,
                occurredAt: occurredAt,
                eventDay: day,
                entityType: entityType,
                entityID: entityID,
                action: action,
                beforeJSON: beforeJSON,
                afterJSON: afterJSON,
                goalPathSnapshot: path
            )
        }
    }

    private func loadPreferences(db: SQLCipherConnection) throws -> AppPreferences {
        let rows = try db.query("SELECT key, value FROM preferences;")
        var dict: [String: String] = [:]
        for row in rows {
            if case .text(let k) = row[0], case .text(let v) = row[1] {
                dict[k] = v
            }
        }
        var prefs = AppPreferences()
        if let v = dict["morning_reminder_enabled"] { prefs.morningReminderEnabled = (v == "1") }
        if let v = dict["morning_reminder_minutes"].flatMap(Int.init) { prefs.morningReminderMinutes = v }
        if let v = dict["weekly_review_reminder_enabled"] { prefs.weeklyReviewReminderEnabled = (v == "1") }
        if let v = dict["weekly_review_reminder_minutes"].flatMap(Int.init) { prefs.weeklyReviewReminderMinutes = v }
        if let v = dict["idle_lock_minutes"].flatMap(Int.init), [1, 5, 15, 30].contains(v) { prefs.idleLockMinutes = v }
        if let v = dict["last_successful_export_at"] { prefs.lastSuccessfulExportAt = UTCInstantCoder.decode(v) }
        if let v = dict["show_backup_reminder_banner"] { prefs.showBackupReminderBanner = (v == "1") }
        return prefs
    }

    // MARK: - Goal CRUD

    func saveGoal(_ goal: Goal) throws -> Goal {
        let trimmed = goal.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw DomainValidationError.emptyTitle }
        guard goal.manualTarget > 0 else { throw DomainValidationError.invalidTargetValue }

        let db = try requireConn()
        let allGoals = try loadGoals(db: db)
        let existing = allGoals.first { $0.id == goal.id }

        try GoalHierarchy.validate(
            goalID: goal.id,
            level: goal.level,
            parentID: goal.parentID,
            periodStart: goal.periodStart,
            periodEnd: goal.periodEnd,
            allGoals: allGoals
        )

        var updated = goal
        updated.title = trimmed
        let now = clock.now
        if existing == nil {
            updated.createdAt = now
        }
        updated.updatedAt = now

        try db.transaction {
            try db.execute("""
                INSERT INTO goals (
                    id, parent_id, level, period_start, period_end, title, purpose,
                    success_criterion, state, progress_mode, manual_percent,
                    manual_current, manual_target, sort_order, is_archived,
                    created_at, updated_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET
                    parent_id = excluded.parent_id,
                    level = excluded.level,
                    period_start = excluded.period_start,
                    period_end = excluded.period_end,
                    title = excluded.title,
                    purpose = excluded.purpose,
                    success_criterion = excluded.success_criterion,
                    state = excluded.state,
                    progress_mode = excluded.progress_mode,
                    manual_percent = excluded.manual_percent,
                    manual_current = excluded.manual_current,
                    manual_target = excluded.manual_target,
                    sort_order = excluded.sort_order,
                    is_archived = excluded.is_archived,
                    updated_at = excluded.updated_at;
                """, bindings: [
                .text(updated.id.uuidString),
                updated.parentID.map { .text($0.uuidString) } ?? .null,
                .text(updated.level.rawValue),
                updated.periodStart.map { .text($0.stringValue) } ?? .null,
                updated.periodEnd.map { .text($0.stringValue) } ?? .null,
                .text(updated.title),
                .text(updated.purpose),
                .text(updated.successCriterion),
                .text(updated.state.rawValue),
                .text(updated.progressMode.rawValue),
                .real(updated.manualPercent),
                .real(updated.manualCurrent),
                .real(updated.manualTarget),
                .integer(Int64(updated.sortOrder)),
                .integer(updated.isArchived ? 1 : 0),
                .text(UTCInstantCoder.encode(updated.createdAt)),
                .text(UTCInstantCoder.encode(updated.updatedAt))
            ])

            let updatedGoals = try loadGoals(db: db)
            let path = GoalHierarchy.pathString(of: updated.id, in: updatedGoals)

            let progressChanged = existing.map {
                $0.manualPercent != updated.manualPercent ||
                $0.manualCurrent != updated.manualCurrent ||
                $0.manualTarget != updated.manualTarget ||
                $0.progressMode != updated.progressMode
            } ?? true

            let action: String
            if existing == nil {
                action = "created"
            } else if existing?.parentID != updated.parentID {
                action = "moved"
            } else if existing?.isArchived != updated.isArchived {
                action = updated.isArchived ? "archived" : "restored"
            } else if existing?.state != updated.state {
                action = "state_\(updated.state.rawValue)"
            } else if progressChanged {
                action = "progress_updated"
            } else {
                action = "updated"
            }

            try appendEvent(
                db: db,
                entityType: "goal",
                entityID: updated.id,
                action: action,
                before: existing.map(Self.goalSummaryJSON) ?? "{}",
                after: Self.goalSummaryJSON(updated),
                goalPathSnapshot: path,
                now: now
            )
        }
        return updated
    }

    // MARK: - Task CRUD

    func saveTask(_ task: TaskItem, actionOverride: String? = nil) throws -> TaskItem {
        let trimmed = task.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw DomainValidationError.emptyTitle }
        try SchedulingLogic.validateTimes(plannedDay: task.plannedDay, startMinutes: task.startMinutes, endMinutes: task.endMinutes)

        let db = try requireConn()
        let existingTasks = try loadTasks(db: db)
        let existing = existingTasks.first { $0.id == task.id }
        let goals = try loadGoals(db: db)

        var updated = task
        updated.title = trimmed
        let now = clock.now
        if existing == nil {
            updated.createdAt = now
        }
        if updated.state == .done && existing?.state != .done {
            updated.completedAt = now
        } else if updated.state != .done {
            // Preserve prior completion events in `events` table while clearing current done flag.
            updated.completedAt = nil
        }
        updated.updatedAt = now

        try db.transaction {
            try upsertTaskRow(db: db, task: updated)

            let path = updated.goalID.map { GoalHierarchy.pathString(of: $0, in: goals) } ?? ""
            let action: String
            if let actionOverride {
                action = actionOverride
            } else if existing == nil {
                action = "created"
            } else if existing?.state != updated.state {
                action = updated.state == .done ? "completed" : (updated.state == .open && existing?.state == .done ? "reopened" : "state_\(updated.state.rawValue)")
            } else if existing?.plannedDay != updated.plannedDay || existing?.startMinutes != updated.startMinutes || existing?.endMinutes != updated.endMinutes {
                action = "rescheduled"
            } else if existing?.goalID != updated.goalID {
                action = "relinked_goal"
            } else {
                action = "updated"
            }

            try appendEvent(
                db: db,
                entityType: "task",
                entityID: updated.id,
                action: action,
                before: existing.map(Self.taskSummaryJSON) ?? "{}",
                after: Self.taskSummaryJSON(updated),
                goalPathSnapshot: path,
                now: now
            )
        }
        return updated
    }

    private func upsertTaskRow(db: SQLCipherConnection, task: TaskItem) throws {
        try db.execute("""
            INSERT INTO tasks (
                id, goal_id, title, details, due_day, planned_day,
                start_minutes, end_minutes, state, completed_at, is_priority,
                recurrence_id, original_occurrence_day, is_skipped, sort_order,
                created_at, updated_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                goal_id = excluded.goal_id,
                title = excluded.title,
                details = excluded.details,
                due_day = excluded.due_day,
                planned_day = excluded.planned_day,
                start_minutes = excluded.start_minutes,
                end_minutes = excluded.end_minutes,
                state = excluded.state,
                completed_at = excluded.completed_at,
                is_priority = excluded.is_priority,
                recurrence_id = excluded.recurrence_id,
                original_occurrence_day = excluded.original_occurrence_day,
                is_skipped = excluded.is_skipped,
                sort_order = excluded.sort_order,
                updated_at = excluded.updated_at;
            """, bindings: [
            .text(task.id.uuidString),
            task.goalID.map { .text($0.uuidString) } ?? .null,
            .text(task.title),
            .text(task.details),
            task.dueDay.map { .text($0.stringValue) } ?? .null,
            task.plannedDay.map { .text($0.stringValue) } ?? .null,
            task.startMinutes.map { .integer(Int64($0)) } ?? .null,
            task.endMinutes.map { .integer(Int64($0)) } ?? .null,
            .text(task.state.rawValue),
            task.completedAt.map { .text(UTCInstantCoder.encode($0)) } ?? .null,
            .integer(task.isPriority ? 1 : 0),
            task.recurrenceID.map { .text($0.uuidString) } ?? .null,
            task.originalOccurrenceDay.map { .text($0.stringValue) } ?? .null,
            .integer(task.isSkipped ? 1 : 0),
            .integer(Int64(task.sortOrder)),
            .text(UTCInstantCoder.encode(task.createdAt)),
            .text(UTCInstantCoder.encode(task.updatedAt))
        ])
    }

    // MARK: - Recurrence Series

    func saveSeries(_ series: TaskSeries, generatingThrough horizonEnd: LocalDay) throws -> TaskSeries {
        let trimmed = series.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw DomainValidationError.emptyTitle }
        if series.pattern == .weekly && series.weekdayMask == 0 {
            throw DomainValidationError.missingRecurrenceWeekdays
        }
        if let end = series.endDay, end < series.startDay {
            throw DomainValidationError.invalidDateRange
        }
        try SchedulingLogic.validateTimes(plannedDay: series.startDay, startMinutes: series.startMinutes, endMinutes: series.endMinutes)

        let db = try requireConn()
        var updated = series
        updated.title = trimmed
        let now = clock.now
        updated.updatedAt = now

        try db.transaction {
            try upsertSeriesRow(db: db, series: updated)
            try generateMissingRecurrences(db: db, through: horizonEnd)
        }
        return updated
    }

    func skipOccurrence(task: TaskItem, scope: RecurrenceEditScope) throws {
        guard let seriesID = task.recurrenceID, let origDay = task.originalOccurrenceDay else {
            var canceled = task
            canceled.state = .canceled
            _ = try saveTask(canceled, actionOverride: "canceled")
            return
        }
        let db = try requireConn()
        let now = clock.now
        let allSeries = try loadSeries(db: db)
        guard var series = allSeries.first(where: { $0.id == seriesID }) else { return }

        try db.transaction {
            switch scope {
            case .thisOccurrence:
                series.skippedDays.insert(origDay)
                series.updatedAt = now
                try upsertSeriesRow(db: db, series: series)
                var skipped = task
                skipped.isSkipped = true
                skipped.state = .canceled
                skipped.updatedAt = now
                try upsertTaskRow(db: db, task: skipped)
            case .thisAndFuture:
                let dayBefore = calendar.addingDays(-1, to: origDay)
                series.endDay = dayBefore < series.startDay ? nil : dayBefore
                if dayBefore < series.startDay {
                    series.skippedDays.insert(origDay)
                    series.endDay = series.startDay
                    series.skippedDays.insert(series.startDay)
                }
                series.updatedAt = now
                try upsertSeriesRow(db: db, series: series)
                try db.execute("""
                    UPDATE tasks
                    SET is_skipped = 1, state = 'canceled', updated_at = ?
                    WHERE recurrence_id = ? AND original_occurrence_day >= ? AND state = 'open';
                    """, bindings: [
                    .text(UTCInstantCoder.encode(now)),
                    .text(seriesID.uuidString),
                    .text(origDay.stringValue)
                ])
            }
            try appendEvent(
                db: db,
                entityType: "task",
                entityID: task.id,
                action: "skipped_occurrence",
                before: Self.taskSummaryJSON(task),
                after: "{\"scope\":\"\(scope.rawValue)\"}",
                goalPathSnapshot: "",
                now: now
            )
        }
    }

    func updateFutureOccurrences(fromTask task: TaskItem, newTitle: String, newStartMinutes: Int?, newEndMinutes: Int?, newGoalID: UUID?, horizonEnd: LocalDay) throws {
        guard let seriesID = task.recurrenceID, let origDay = task.originalOccurrenceDay else { return }
        try SchedulingLogic.validateTimes(plannedDay: task.plannedDay ?? origDay, startMinutes: newStartMinutes, endMinutes: newEndMinutes)
        let db = try requireConn()
        let now = clock.now
        let allSeries = try loadSeries(db: db)
        guard var series = allSeries.first(where: { $0.id == seriesID }) else { return }

        try db.transaction {
            series.title = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            series.startMinutes = newStartMinutes
            series.endMinutes = newEndMinutes
            series.goalID = newGoalID
            series.updatedAt = now
            try upsertSeriesRow(db: db, series: series)

            // Update only open future instances that still sit on their original occurrence date
            // (preserving completed, past, and already-rescheduled future instances explicitly).
            try db.execute("""
                UPDATE tasks
                SET title = ?, start_minutes = ?, end_minutes = ?, goal_id = ?, updated_at = ?
                WHERE recurrence_id = ?
                  AND original_occurrence_day >= ?
                  AND planned_day = original_occurrence_day
                  AND state = 'open'
                  AND is_skipped = 0;
                """, bindings: [
                .text(series.title),
                newStartMinutes.map { .integer(Int64($0)) } ?? .null,
                newEndMinutes.map { .integer(Int64($0)) } ?? .null,
                newGoalID.map { .text($0.uuidString) } ?? .null,
                .text(UTCInstantCoder.encode(now)),
                .text(seriesID.uuidString),
                .text(origDay.stringValue)
            ])

            try generateMissingRecurrences(db: db, through: horizonEnd)
        }
    }

    private func upsertSeriesRow(db: SQLCipherConnection, series: TaskSeries) throws {
        let skippedStrings = series.skippedDays.map(\.stringValue).sorted()
        let skippedData = (try? JSONEncoder().encode(skippedStrings)) ?? Data("[]".utf8)
        let skippedJSON = String(decoding: skippedData, as: UTF8.self)

        try db.execute("""
            INSERT INTO series (
                id, pattern, weekday_mask, start_day, end_day, goal_id,
                title, details, start_minutes, end_minutes, skipped_days_json,
                created_at, updated_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                pattern = excluded.pattern,
                weekday_mask = excluded.weekday_mask,
                start_day = excluded.start_day,
                end_day = excluded.end_day,
                goal_id = excluded.goal_id,
                title = excluded.title,
                details = excluded.details,
                start_minutes = excluded.start_minutes,
                end_minutes = excluded.end_minutes,
                skipped_days_json = excluded.skipped_days_json,
                updated_at = excluded.updated_at;
            """, bindings: [
            .text(series.id.uuidString),
            .text(series.pattern.rawValue),
            .integer(Int64(series.weekdayMask)),
            .text(series.startDay.stringValue),
            series.endDay.map { .text($0.stringValue) } ?? .null,
            series.goalID.map { .text($0.uuidString) } ?? .null,
            .text(series.title),
            .text(series.details),
            series.startMinutes.map { .integer(Int64($0)) } ?? .null,
            series.endMinutes.map { .integer(Int64($0)) } ?? .null,
            .text(skippedJSON),
            .text(UTCInstantCoder.encode(series.createdAt)),
            .text(UTCInstantCoder.encode(series.updatedAt))
        ])
    }

    private func generateMissingRecurrences(db: SQLCipherConnection, through horizonEnd: LocalDay) throws {
        let allSeries = try loadSeries(db: db)
        guard !allSeries.isEmpty else { return }

        let keyRows = try db.query("""
            SELECT recurrence_id, original_occurrence_day
            FROM tasks
            WHERE recurrence_id IS NOT NULL AND original_occurrence_day IS NOT NULL;
            """)
        var existingKeys = Set<String>()
        for row in keyRows {
            if case .text(let sid) = row[0], case .text(let day) = row[1] {
                existingKeys.insert("\(sid)::\(day)")
            }
        }

        let now = clock.now
        for s in allSeries {
            let newItems = RecurrenceEngine.missingOccurrences(
                for: s,
                through: horizonEnd,
                existingKeys: existingKeys,
                calendar: calendar
            )
            for var item in newItems {
                item.createdAt = now
                item.updatedAt = now
                try upsertTaskRow(db: db, task: item)
                if let orig = item.originalOccurrenceDay {
                    existingKeys.insert(RecurrenceEngine.occurrenceKey(seriesID: s.id, originalDay: orig))
                }
            }
        }
    }

    // MARK: - Entries (Morning, Freeform Notes, Reviews)

    /// Saves a morning or review field (unique on `localDay + type`).
    /// Avoids creating empty rows on navigation when body is blank and no row exists yet.
    func upsertUniqueEntry(localDay: LocalDay, type: EntryType, body: String, goalIDs: [UUID]) throws -> Entry? {
        let db = try requireConn()
        let existingRows = try db.query(
            "SELECT id, created_at FROM entries WHERE local_day = ? AND type = ?;",
            bindings: [.text(localDay.stringValue), .text(type.rawValue)]
        )
        let isBlank = body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        if existingRows.isEmpty && isBlank && goalIDs.isEmpty {
            return nil
        }

        let now = clock.now
        let entryID: UUID
        let createdAt: Date
        if let row = existingRows.first,
           case .text(let idStr) = row[0], let id = UUID(uuidString: idStr),
           case .text(let cStr) = row[1], let cDate = UTCInstantCoder.decode(cStr) {
            entryID = id
            createdAt = cDate
        } else {
            entryID = UUID()
            createdAt = now
        }

        let uniqueGoalIDs = Array(Set(goalIDs)).sorted { $0.uuidString < $1.uuidString }
        try db.transaction {
            try db.execute("""
                INSERT INTO entries (id, local_day, type, body, created_at, updated_at)
                VALUES (?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET
                    body = excluded.body,
                    updated_at = excluded.updated_at;
                """, bindings: [
                .text(entryID.uuidString),
                .text(localDay.stringValue),
                .text(type.rawValue),
                .text(body),
                .text(UTCInstantCoder.encode(createdAt)),
                .text(UTCInstantCoder.encode(now))
            ])
            try db.execute("DELETE FROM entry_goals WHERE entry_id = ?;", bindings: [.text(entryID.uuidString)])
            for gid in uniqueGoalIDs {
                try db.execute(
                    "INSERT INTO entry_goals (entry_id, goal_id) VALUES (?, ?);",
                    bindings: [.text(entryID.uuidString), .text(gid.uuidString)]
                )
            }
        }
        return Entry(id: entryID, localDay: localDay, type: type, body: body, goalIDs: uniqueGoalIDs, createdAt: createdAt, updatedAt: now)
    }

    func saveFreeformEntry(_ entry: Entry) throws -> Entry {
        let db = try requireConn()
        let now = clock.now
        let existing = try db.query("SELECT created_at FROM entries WHERE id = ?;", bindings: [.text(entry.id.uuidString)])
        let createdAt = existing.first.flatMap { row -> Date? in
            if case .text(let s) = row[0] { return UTCInstantCoder.decode(s) }
            return nil
        } ?? now

        let uniqueGoalIDs = Array(Set(entry.goalIDs)).sorted { $0.uuidString < $1.uuidString }
        try db.transaction {
            try db.execute("""
                INSERT INTO entries (id, local_day, type, body, created_at, updated_at)
                VALUES (?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET
                    local_day = excluded.local_day,
                    type = excluded.type,
                    body = excluded.body,
                    updated_at = excluded.updated_at;
                """, bindings: [
                .text(entry.id.uuidString),
                .text(entry.localDay.stringValue),
                .text(entry.type.rawValue),
                .text(entry.body),
                .text(UTCInstantCoder.encode(createdAt)),
                .text(UTCInstantCoder.encode(now))
            ])
            try db.execute("DELETE FROM entry_goals WHERE entry_id = ?;", bindings: [.text(entry.id.uuidString)])
            for gid in uniqueGoalIDs {
                try db.execute(
                    "INSERT INTO entry_goals (entry_id, goal_id) VALUES (?, ?);",
                    bindings: [.text(entry.id.uuidString), .text(gid.uuidString)]
                )
            }
        }
        return Entry(id: entry.id, localDay: entry.localDay, type: entry.type, body: entry.body, goalIDs: uniqueGoalIDs, createdAt: createdAt, updatedAt: now)
    }

    // MARK: - References (Cross-Year Reference Docs)

    func setReferenceGoal(noteID: UUID, goalID: UUID, linked: Bool) throws {
        let db = try requireConn()
        let sql = linked
            ? "INSERT OR IGNORE INTO library_note_goals(library_note_id, goal_id) VALUES (?, ?);"
            : "DELETE FROM library_note_goals WHERE library_note_id = ? AND goal_id = ?;"
        try db.execute(sql, bindings: [.text(noteID.uuidString), .text(goalID.uuidString)])
    }

    func setReference(entryID: UUID, noteID: UUID, linked: Bool) throws {
        let db = try requireConn()
        let sql = linked
            ? "INSERT OR IGNORE INTO entry_references(entry_id, library_note_id) VALUES (?, ?);"
            : "DELETE FROM entry_references WHERE entry_id = ? AND library_note_id = ?;"
        try db.execute(sql, bindings: [.text(entryID.uuidString), .text(noteID.uuidString)])
    }

    func saveLibraryNote(_ note: LibraryNote, sourceEntryID: UUID? = nil) throws -> LibraryNote {
        let trimmedTitle = note.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else { throw DomainValidationError.emptyTitle }
        let trimmedCategory = note.category.trimmingCharacters(in: .whitespacesAndNewlines)
        let category = trimmedCategory.isEmpty ? "General" : trimmedCategory

        let db = try requireConn()
        let now = clock.now
        let existing = try db.query("SELECT created_at FROM library_notes WHERE id = ?;", bindings: [.text(note.id.uuidString)])
        let createdAt = existing.first.flatMap { row -> Date? in
            if case .text(let s) = row[0] { return UTCInstantCoder.decode(s) }
            return nil
        } ?? now

        let uniqueGoalIDs = Array(Set(note.goalIDs)).sorted { $0.uuidString < $1.uuidString }
        try db.transaction {
            try db.execute("""
                INSERT INTO library_notes (id, title, category, body, is_pinned, created_at, updated_at)
                VALUES (?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET
                    title = excluded.title,
                    category = excluded.category,
                    body = excluded.body,
                    is_pinned = excluded.is_pinned,
                    updated_at = excluded.updated_at;
                """, bindings: [
                .text(note.id.uuidString),
                .text(trimmedTitle),
                .text(category),
                .text(note.body),
                .integer(note.isPinned ? 1 : 0),
                .text(UTCInstantCoder.encode(createdAt)),
                .text(UTCInstantCoder.encode(now))
            ])
            if let sourceEntryID {
                try setReference(entryID: sourceEntryID, noteID: note.id, linked: true)
            }
            try db.execute("DELETE FROM library_note_goals WHERE library_note_id = ?;", bindings: [.text(note.id.uuidString)])
            for gid in uniqueGoalIDs {
                try db.execute(
                    "INSERT INTO library_note_goals (library_note_id, goal_id) VALUES (?, ?);",
                    bindings: [.text(note.id.uuidString), .text(gid.uuidString)]
                )
            }
        }
        return LibraryNote(
            id: note.id, title: trimmedTitle, category: category,
            body: note.body, isPinned: note.isPinned, goalIDs: uniqueGoalIDs,
            createdAt: createdAt, updatedAt: now
        )
    }

    func deleteLibraryNote(id: UUID) throws {
        let db = try requireConn()
        try db.transaction {
            try db.execute("DELETE FROM linked_files WHERE target_type = 'library_note' AND target_id = ?;", bindings: [.text(id.uuidString)])
            try db.execute("DELETE FROM library_notes WHERE id = ?;", bindings: [.text(id.uuidString)])
        }
    }

    // MARK: - Linked Files

    func saveLinkedFile(_ file: LinkedFile) throws -> LinkedFile {
        let db = try requireConn()
        let now = clock.now
        var updated = file
        updated.updatedAt = now
        try db.execute("""
            INSERT INTO linked_files (
                id, target_type, target_id, display_name, last_known_path,
                bookmark_data, note, created_at, updated_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                display_name = excluded.display_name,
                last_known_path = excluded.last_known_path,
                bookmark_data = excluded.bookmark_data,
                note = excluded.note,
                updated_at = excluded.updated_at;
            """, bindings: [
            .text(updated.id.uuidString),
            .text(updated.targetType.rawValue),
            .text(updated.targetID.uuidString),
            .text(updated.displayName),
            .text(updated.lastKnownPath),
            .blob(updated.bookmarkData),
            .text(updated.note),
            .text(UTCInstantCoder.encode(updated.createdAt)),
            .text(UTCInstantCoder.encode(updated.updatedAt))
        ])
        return updated
    }

    /// Removes only the database link — never touches or deletes the external file on disk.
    func unlinkFile(id: UUID) throws {
        let db = try requireConn()
        try db.execute("DELETE FROM linked_files WHERE id = ?;", bindings: [.text(id.uuidString)])
    }

    // MARK: - Preferences

    func savePreferences(_ prefs: AppPreferences) throws {
        let db = try requireConn()
        let pairs: [(String, String)] = [
            ("morning_reminder_enabled", prefs.morningReminderEnabled ? "1" : "0"),
            ("morning_reminder_minutes", "\(prefs.morningReminderMinutes)"),
            ("weekly_review_reminder_enabled", prefs.weeklyReviewReminderEnabled ? "1" : "0"),
            ("weekly_review_reminder_minutes", "\(prefs.weeklyReviewReminderMinutes)"),
            ("idle_lock_minutes", "\(prefs.idleLockMinutes)"),
            ("last_successful_export_at", prefs.lastSuccessfulExportAt.map(UTCInstantCoder.encode) ?? ""),
            ("show_backup_reminder_banner", prefs.showBackupReminderBanner ? "1" : "0")
        ]
        try db.transaction {
            for (k, v) in pairs {
                try db.execute(
                    "INSERT INTO preferences (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value;",
                    bindings: [.text(k), .text(v)]
                )
            }
        }
    }

    // MARK: - Literal Search (Escaped LIKE)

    func search(query: String) throws -> [QuickFindResult] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let db = try requireConn()
        let pattern = "%\(VaultSchema.escapeLikePattern(trimmed))%"
        var results: [QuickFindResult] = []

        let goalRows = try db.query("""
            SELECT id, title, level, period_start FROM goals
            WHERE title LIKE ? ESCAPE '\\' OR purpose LIKE ? ESCAPE '\\' OR success_criterion LIKE ? ESCAPE '\\'
            ORDER BY is_archived ASC, updated_at DESC LIMIT 20;
            """, bindings: [.text(pattern), .text(pattern), .text(pattern)])
        for row in goalRows {
            if case .text(let idStr) = row[0], let id = UUID(uuidString: idStr),
               case .text(let title) = row[1],
               case .text(let level) = row[2] {
                let day: LocalDay? = if case .text(let d) = row[3] { LocalDay(parsing: d) } else { nil }
                results.append(QuickFindResult(id: "goal-\(idStr)", kind: .goal, entityID: id, title: title, subtitle: level.capitalized, day: day))
            }
        }

        let taskRows = try db.query("""
            SELECT id, title, planned_day, state FROM tasks
            WHERE is_skipped = 0 AND (title LIKE ? ESCAPE '\\' OR details LIKE ? ESCAPE '\\')
            ORDER BY updated_at DESC LIMIT 20;
            """, bindings: [.text(pattern), .text(pattern)])
        for row in taskRows {
            if case .text(let idStr) = row[0], let id = UUID(uuidString: idStr),
               case .text(let title) = row[1],
               case .text(let state) = row[3] {
                let day: LocalDay? = if case .text(let d) = row[2] { LocalDay(parsing: d) } else { nil }
                let sub = [day?.stringValue, state.capitalized].compactMap { $0 }.joined(separator: " · ")
                results.append(QuickFindResult(id: "task-\(idStr)", kind: .task, entityID: id, title: title, subtitle: sub, day: day))
            }
        }

        let entryRows = try db.query("""
            SELECT id, local_day, type, body FROM entries
            WHERE body LIKE ? ESCAPE '\\'
            ORDER BY local_day DESC, updated_at DESC LIMIT 25;
            """, bindings: [.text(pattern)])
        for row in entryRows {
            if case .text(let idStr) = row[0], let id = UUID(uuidString: idStr),
               case .text(let dStr) = row[1], let day = LocalDay(parsing: dStr),
               case .text(let typeStr) = row[2],
               case .text(let body) = row[3] {
                let preview = String(body.replacingOccurrences(of: "\n", with: " ").prefix(80))
                let typeName = EntryType(rawValue: typeStr)?.displayName ?? typeStr
                results.append(QuickFindResult(id: "entry-\(idStr)", kind: .entry, entityID: id, title: preview, subtitle: "\(typeName) · \(day.stringValue)", day: day))
            }
        }

        let libRows = try db.query("""
            SELECT id, title, category, body FROM library_notes
            WHERE title LIKE ? ESCAPE '\\' OR category LIKE ? ESCAPE '\\' OR body LIKE ? ESCAPE '\\'
            ORDER BY is_pinned DESC, updated_at DESC LIMIT 20;
            """, bindings: [.text(pattern), .text(pattern), .text(pattern)])
        for row in libRows {
            if case .text(let idStr) = row[0], let id = UUID(uuidString: idStr),
               case .text(let title) = row[1],
               case .text(let category) = row[2] {
                results.append(QuickFindResult(id: "library-\(idStr)", kind: .libraryNote, entityID: id, title: title, subtitle: "Reference · \(category)", day: nil))
            }
        }

        let fileRows = try db.query("""
            SELECT id, display_name, last_known_path FROM linked_files
            WHERE display_name LIKE ? ESCAPE '\\' OR note LIKE ? ESCAPE '\\' OR last_known_path LIKE ? ESCAPE '\\'
            ORDER BY display_name ASC LIMIT 20;
            """, bindings: [.text(pattern), .text(pattern), .text(pattern)])
        for row in fileRows {
            if case .text(let idStr) = row[0], let id = UUID(uuidString: idStr),
               case .text(let name) = row[1],
               case .text(let path) = row[2] {
                results.append(QuickFindResult(id: "file-\(idStr)", kind: .linkedFile, entityID: id, title: name, subtitle: path, day: nil))
            }
        }

        return results
    }

    // MARK: - Transactional Export

    func exportAllTables(to tempURL: URL, passphrase: SensitiveBytes) throws -> [String: Int64] {
        let source = try requireConn()
        try? FileManager.default.removeItem(at: tempURL)

        let dest = try SQLCipherConnection.open(url: tempURL, key: .passphrase(passphrase), readOnly: false, createIfMissing: true)
        defer { dest.close() }

        let version = try source.userVersion()
        try VaultSchema.applyLatest(dest, createdAt: clock.now)

        var counts: [String: Int64] = [:]
        try dest.transaction {
            try dest.execute("DELETE FROM vault_metadata;")
            for table in BackupService.tableCopyOrder {
                guard let columns = VaultSchema.expectedTables[table] else { continue }
                let colList = columns.joined(separator: ", ")
                let placeholders = Array(repeating: "?", count: columns.count).joined(separator: ", ")
                let rows = try source.query("SELECT \(colList) FROM \(table);")
                for row in rows {
                    try dest.execute("INSERT INTO \(table) (\(colList)) VALUES (\(placeholders));", bindings: row)
                }
                counts[table] = Int64(rows.count)
            }
        }
        try dest.setUserVersion(version)
        try dest.verifyIntegrity()
        return counts
    }

    // MARK: - Descendant Recursive CTE

    func descendantGoalIDs(of rootID: UUID) throws -> [UUID] {
        let db = try requireConn()
        let rows = try db.query("""
            WITH RECURSIVE tree(id) AS (
                SELECT id FROM goals WHERE id = ?
                UNION
                SELECT g.id FROM goals g JOIN tree t ON g.parent_id = t.id
            )
            SELECT id FROM tree;
            """, bindings: [.text(rootID.uuidString)])
        return rows.compactMap { row -> UUID? in
            if case .text(let s) = row[0] { return UUID(uuidString: s) }
            return nil
        }
    }

    // MARK: - Events & Decoders

    private func appendEvent(
        db: SQLCipherConnection,
        entityType: String,
        entityID: UUID,
        action: String,
        before: String,
        after: String,
        goalPathSnapshot: String,
        now: Date
    ) throws {
        let eventDay = calendar.localDay(from: now)
        try db.execute("""
            INSERT INTO events (id, occurred_at, event_day, entity_type, entity_id, action, before_json, after_json, goal_path_snapshot)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?);
            """, bindings: [
            .text(UUID().uuidString),
            .text(UTCInstantCoder.encode(now)),
            .text(eventDay.stringValue),
            .text(entityType),
            .text(entityID.uuidString),
            .text(action),
            .text(before),
            .text(after),
            .text(goalPathSnapshot)
        ])
    }

    private static func goalSummaryJSON(_ g: Goal) -> String {
        let dict: [String: String] = [
            "title": g.title,
            "state": g.state.rawValue,
            "parent_id": g.parentID?.uuidString ?? "",
            "progress_mode": g.progressMode.rawValue,
            "manual_percent": "\(g.manualPercent)",
            "manual_current": "\(g.manualCurrent)",
            "manual_target": "\(g.manualTarget)",
            "archived": g.isArchived ? "1" : "0"
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: dict) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }

    private static func taskSummaryJSON(_ t: TaskItem) -> String {
        let dict: [String: String] = [
            "title": t.title,
            "state": t.state.rawValue,
            "goal_id": t.goalID?.uuidString ?? "",
            "planned_day": t.plannedDay?.stringValue ?? "",
            "due_day": t.dueDay?.stringValue ?? "",
            "start_minutes": t.startMinutes.map(String.init) ?? "",
            "end_minutes": t.endMinutes.map(String.init) ?? ""
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: dict) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }

    private static func decodeGoal(_ row: [SQLiteValue]) -> Goal? {
        guard case .text(let idStr) = row[0], let id = UUID(uuidString: idStr),
              case .text(let levelStr) = row[2], let level = GoalLevel(rawValue: levelStr),
              case .text(let title) = row[5],
              case .text(let purpose) = row[6],
              case .text(let criterion) = row[7],
              case .text(let stateStr) = row[8], let state = GoalState(rawValue: stateStr),
              case .text(let modeStr) = row[9], let mode = ProgressMode(rawValue: modeStr),
              case .real(let mPct) = row[10],
              case .real(let mCur) = row[11],
              case .real(let mTgt) = row[12],
              case .integer(let sort) = row[13],
              case .integer(let archived) = row[14],
              case .text(let cStr) = row[15], let createdAt = UTCInstantCoder.decode(cStr),
              case .text(let uStr) = row[16], let updatedAt = UTCInstantCoder.decode(uStr)
        else { return nil }
        let parentID: UUID? = if case .text(let p) = row[1] { UUID(uuidString: p) } else { nil }
        let pStart: LocalDay? = if case .text(let s) = row[3] { LocalDay(parsing: s) } else { nil }
        let pEnd: LocalDay? = if case .text(let e) = row[4] { LocalDay(parsing: e) } else { nil }
        return Goal(
            id: id, parentID: parentID, level: level,
            periodStart: pStart, periodEnd: pEnd,
            title: title, purpose: purpose, successCriterion: criterion,
            state: state, progressMode: mode,
            manualPercent: mPct, manualCurrent: mCur, manualTarget: mTgt,
            sortOrder: Int(sort), isArchived: archived != 0,
            createdAt: createdAt, updatedAt: updatedAt
        )
    }

    private static func decodeTask(_ row: [SQLiteValue]) -> TaskItem? {
        guard case .text(let idStr) = row[0], let id = UUID(uuidString: idStr),
              case .text(let title) = row[2],
              case .text(let details) = row[3],
              case .text(let stateStr) = row[8], let state = TaskState(rawValue: stateStr),
              case .integer(let isPrio) = row[10],
              case .integer(let isSkipped) = row[13],
              case .integer(let sort) = row[14],
              case .text(let cStr) = row[15], let createdAt = UTCInstantCoder.decode(cStr),
              case .text(let uStr) = row[16], let updatedAt = UTCInstantCoder.decode(uStr)
        else { return nil }
        let goalID: UUID? = if case .text(let g) = row[1] { UUID(uuidString: g) } else { nil }
        let dueDay: LocalDay? = if case .text(let d) = row[4] { LocalDay(parsing: d) } else { nil }
        let plannedDay: LocalDay? = if case .text(let p) = row[5] { LocalDay(parsing: p) } else { nil }
        let startMin: Int? = if case .integer(let s) = row[6] { Int(s) } else { nil }
        let endMin: Int? = if case .integer(let e) = row[7] { Int(e) } else { nil }
        let completedAt: Date? = if case .text(let c) = row[9] { UTCInstantCoder.decode(c) } else { nil }
        let recID: UUID? = if case .text(let r) = row[11] { UUID(uuidString: r) } else { nil }
        let origDay: LocalDay? = if case .text(let o) = row[12] { LocalDay(parsing: o) } else { nil }
        return TaskItem(
            id: id, goalID: goalID, title: title, details: details,
            dueDay: dueDay, plannedDay: plannedDay,
            startMinutes: startMin, endMinutes: endMin,
            state: state, completedAt: completedAt, isPriority: isPrio != 0,
            recurrenceID: recID, originalOccurrenceDay: origDay,
            isSkipped: isSkipped != 0, sortOrder: Int(sort),
            createdAt: createdAt, updatedAt: updatedAt
        )
    }

    private static func decodeSeries(_ row: [SQLiteValue]) -> TaskSeries? {
        guard case .text(let idStr) = row[0], let id = UUID(uuidString: idStr),
              case .text(let patStr) = row[1], let pattern = RecurrencePattern(rawValue: patStr),
              case .integer(let mask) = row[2],
              case .text(let sStr) = row[3], let startDay = LocalDay(parsing: sStr),
              case .text(let title) = row[6],
              case .text(let details) = row[7],
              case .text(let skippedJSON) = row[10],
              case .text(let cStr) = row[11], let createdAt = UTCInstantCoder.decode(cStr),
              case .text(let uStr) = row[12], let updatedAt = UTCInstantCoder.decode(uStr)
        else { return nil }
        let endDay: LocalDay? = if case .text(let e) = row[4] { LocalDay(parsing: e) } else { nil }
        let goalID: UUID? = if case .text(let g) = row[5] { UUID(uuidString: g) } else { nil }
        let startMin: Int? = if case .integer(let s) = row[8] { Int(s) } else { nil }
        let endMin: Int? = if case .integer(let e) = row[9] { Int(e) } else { nil }
        let skippedArr = (try? JSONDecoder().decode([String].self, from: Data(skippedJSON.utf8))) ?? []
        let skippedSet = Set(skippedArr.compactMap(LocalDay.init(parsing:)))
        return TaskSeries(
            id: id, pattern: pattern, weekdayMask: Int(mask),
            startDay: startDay, endDay: endDay, goalID: goalID,
            title: title, details: details,
            startMinutes: startMin, endMinutes: endMin,
            skippedDays: skippedSet, createdAt: createdAt, updatedAt: updatedAt
        )
    }
}
