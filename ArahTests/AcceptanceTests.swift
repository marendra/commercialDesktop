import Foundation
import XCTest
@testable import Arah

final class AcceptanceTests: XCTestCase {
    private let cal = PlanningCalendar.shared

    private func makeTempDir(_ prefix: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("arah-accept-\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func testEmptyMorningDraftDoesNotCreateRowAndNonEmptyPersistsOnFlush() async throws {
        let dir = try makeTempDir("drafts")
        defer { try? FileManager.default.removeItem(at: dir) }
        let day = LocalDay(year: 2027, month: 1, day: 10)
        let now = cal.date(for: day, minutesOfDay: 6 * 60)

        let manager = VaultManager(rootDirectory: dir, keyStore: InMemoryKeyStore(), calendar: cal, clock: FixedClock(now: now))
        let (_, db, key) = try manager.createNewVault()
        defer { key.clear() }

        // Blank entry must NOT create a row
        let blank = try await db.upsertUniqueEntry(localDay: day, type: .morningAchieved, body: "   \n ", goalIDs: [])
        XCTAssertNil(blank)

        // Rapid sequential edits simulating fast typing before immediate lock
        _ = try await db.upsertUniqueEntry(localDay: day, type: .morningPriority, body: "First draft", goalIDs: [])
        _ = try await db.upsertUniqueEntry(localDay: day, type: .morningPriority, body: "Latest final text — tenang.", goalIDs: [])
        await db.close()

        // Reopen and verify only 1 row exists with the latest text
        let (_, reopened, rKey) = try manager.unlockExistingVault()
        defer { rKey.clear() }
        let snap = try await reopened.loadSnapshot(generatingRecurrencesThrough: cal.addingDays(30, to: day))
        await reopened.close()

        XCTAssertEqual(snap.entries.count, 1)
        XCTAssertEqual(snap.entries.first?.body, "Latest final text — tenang.")
    }

    func testReopenTaskPreservesCompletionEventAndCountsDistinctly() async throws {
        let dir = try makeTempDir("reopen-task")
        defer { try? FileManager.default.removeItem(at: dir) }
        let day = LocalDay(year: 2027, month: 1, day: 11)
        let now = cal.date(for: day, minutesOfDay: 9 * 60)

        let manager = VaultManager(rootDirectory: dir, keyStore: InMemoryKeyStore(), calendar: cal, clock: FixedClock(now: now))
        let (_, db, key) = try manager.createNewVault()
        defer { key.clear() }

        var task = try await db.saveTask(TaskItem(
            id: UUID(), goalID: nil, title: "Draft proposal", details: "",
            dueDay: day, plannedDay: day, startMinutes: nil, endMinutes: nil,
            state: .open, completedAt: nil, isPriority: false,
            recurrenceID: nil, originalOccurrenceDay: nil, isSkipped: false,
            sortOrder: 0, createdAt: now, updatedAt: now
        ))

        task.state = .done
        task = try await db.saveTask(task)
        task.state = .open
        task = try await db.saveTask(task)
        task.state = .done
        task = try await db.saveTask(task)

        let snap = try await db.loadSnapshot(generatingRecurrencesThrough: cal.addingDays(30, to: day))
        await db.close()

        // Current done count is strictly 1 distinct task
        let doneTasks = snap.tasks.filter { $0.state == .done }
        XCTAssertEqual(doneTasks.count, 1)

        // Append-only event history retains BOTH completions and the reopen
        let completedEvents = snap.events.filter { $0.entityID == task.id && $0.action == "completed" }
        let reopenedEvents = snap.events.filter { $0.entityID == task.id && $0.action == "reopened" }
        XCTAssertEqual(completedEvents.count, 2)
        XCTAssertEqual(reopenedEvents.count, 1)
    }

    func testRecurringThisAndFuturePreservesCompletedAndMovedInstances() async throws {
        let dir = try makeTempDir("rec-future")
        defer { try? FileManager.default.removeItem(at: dir) }
        let start = LocalDay(year: 2027, month: 2, day: 1) // Monday
        let now = cal.date(for: start, minutesOfDay: 7 * 60)

        let manager = VaultManager(rootDirectory: dir, keyStore: InMemoryKeyStore(), calendar: cal, clock: FixedClock(now: now))
        let (_, db, key) = try manager.createNewVault()
        defer { key.clear() }

        let series = TaskSeries(
            id: UUID(), pattern: .daily, weekdayMask: 0,
            startDay: start, endDay: LocalDay(year: 2027, month: 2, day: 5),
            goalID: nil, title: "Old title", details: "",
            startMinutes: 7 * 60, endMinutes: 7 * 60 + 30,
            skippedDays: [], createdAt: now, updatedAt: now
        )
        _ = try await db.saveSeries(series, generatingThrough: LocalDay(year: 2027, month: 2, day: 28))
        var snap = try await db.loadSnapshot(generatingRecurrencesThrough: LocalDay(year: 2027, month: 2, day: 28))

        // Complete day 1 and reschedule day 4 to day 6
        var day1 = snap.tasks.first { $0.originalOccurrenceDay == start }!
        day1.state = .done
        _ = try await db.saveTask(day1)

        var day4 = snap.tasks.first { $0.originalOccurrenceDay == LocalDay(year: 2027, month: 2, day: 4) }!
        day4.plannedDay = LocalDay(year: 2027, month: 2, day: 6)
        _ = try await db.saveTask(day4)

        // Edit thisAndFuture starting day 3
        let day3 = snap.tasks.first { $0.originalOccurrenceDay == LocalDay(year: 2027, month: 2, day: 3) }!
        try await db.updateFutureOccurrences(
            fromTask: day3,
            newTitle: "New title",
            newStartMinutes: 8 * 60,
            newEndMinutes: 8 * 60 + 30,
            newGoalID: nil,
            horizonEnd: LocalDay(year: 2027, month: 2, day: 28)
        )

        snap = try await db.loadSnapshot(generatingRecurrencesThrough: LocalDay(year: 2027, month: 2, day: 28))
        await db.close()

        let byOrig = Dictionary(uniqueKeysWithValues: snap.tasks.compactMap { t -> (LocalDay, TaskItem)? in
            guard let o = t.originalOccurrenceDay else { return nil }
            return (o, t)
        })
        XCTAssertEqual(byOrig[LocalDay(year: 2027, month: 2, day: 1)]?.title, "Old title")
        XCTAssertEqual(byOrig[LocalDay(year: 2027, month: 2, day: 1)]?.state, .done)
        XCTAssertEqual(byOrig[LocalDay(year: 2027, month: 2, day: 2)]?.title, "Old title")
        XCTAssertEqual(byOrig[LocalDay(year: 2027, month: 2, day: 3)]?.title, "New title")
        // Already-rescheduled day 4 keeps its old title & moved date
        XCTAssertEqual(byOrig[LocalDay(year: 2027, month: 2, day: 4)]?.title, "Old title")
        XCTAssertEqual(byOrig[LocalDay(year: 2027, month: 2, day: 4)]?.plannedDay, LocalDay(year: 2027, month: 2, day: 6))
        XCTAssertEqual(byOrig[LocalDay(year: 2027, month: 2, day: 5)]?.title, "New title")
    }

    func testMovingGoalSubtreePreservesIDsNotesFilesAndTasks() async throws {
        let dir = try makeTempDir("move-subtree")
        defer { try? FileManager.default.removeItem(at: dir) }
        let now = cal.date(for: LocalDay(year: 2027, month: 1, day: 5), minutesOfDay: 10 * 60)

        let manager = VaultManager(rootDirectory: dir, keyStore: InMemoryKeyStore(), calendar: cal, clock: FixedClock(now: now))
        let (_, db, key) = try manager.createNewVault()
        defer { key.clear() }

        let yearA = try await db.saveGoal(Goal(
            id: UUID(), parentID: nil, level: .year,
            periodStart: LocalDay(year: 2027, month: 1, day: 1), periodEnd: LocalDay(year: 2027, month: 12, day: 31),
            title: "Year A", purpose: "", successCriterion: "", state: .active, progressMode: .automatic,
            manualPercent: 0, manualCurrent: 0, manualTarget: 1, sortOrder: 0, isArchived: false, createdAt: now, updatedAt: now
        ))
        let yearB = try await db.saveGoal(Goal(
            id: UUID(), parentID: nil, level: .year,
            periodStart: LocalDay(year: 2027, month: 1, day: 1), periodEnd: LocalDay(year: 2027, month: 12, day: 31),
            title: "Year B", purpose: "", successCriterion: "", state: .active, progressMode: .automatic,
            manualPercent: 0, manualCurrent: 0, manualTarget: 1, sortOrder: 1, isArchived: false, createdAt: now, updatedAt: now
        ))
        var childQ = try await db.saveGoal(Goal(
            id: UUID(), parentID: yearA.id, level: .quarter,
            periodStart: LocalDay(year: 2027, month: 1, day: 1), periodEnd: LocalDay(year: 2027, month: 3, day: 31),
            title: "Q1 Move Me", purpose: "", successCriterion: "", state: .active, progressMode: .automatic,
            manualPercent: 0, manualCurrent: 0, manualTarget: 1, sortOrder: 0, isArchived: false, createdAt: now, updatedAt: now
        ))
        let task = try await db.saveTask(TaskItem(
            id: UUID(), goalID: childQ.id, title: "Attached task", details: "",
            dueDay: nil, plannedDay: LocalDay(year: 2027, month: 1, day: 6), startMinutes: nil, endMinutes: nil,
            state: .open, completedAt: nil, isPriority: false, recurrenceID: nil, originalOccurrenceDay: nil,
            isSkipped: false, sortOrder: 0, createdAt: now, updatedAt: now
        ))
        let note = try await db.saveFreeformEntry(Entry(
            id: UUID(), localDay: LocalDay(year: 2027, month: 1, day: 5), type: .observation,
            body: "Linked note", goalIDs: [childQ.id], createdAt: now, updatedAt: now
        ))
        let file = try await db.saveLinkedFile(LinkedFile(
            id: UUID(), targetType: .goal, targetID: childQ.id,
            displayName: "Brief.pdf", lastKnownPath: "/tmp/Brief.pdf",
            bookmarkData: Data([9, 9]), note: "", createdAt: now, updatedAt: now
        ))

        // Move subtree from Year A to Year B
        childQ.parentID = yearB.id
        _ = try await db.saveGoal(childQ)

        let snap = try await db.loadSnapshot(generatingRecurrencesThrough: LocalDay(year: 2027, month: 2, day: 1))
        await db.close()

        XCTAssertEqual(GoalHierarchy.pathString(of: childQ.id, in: snap.goals), "Year B › Q1 Move Me")
        XCTAssertTrue(snap.tasks.contains { $0.id == task.id && $0.goalID == childQ.id })
        XCTAssertTrue(snap.entries.contains { $0.id == note.id && $0.goalIDs == [childQ.id] })
        XCTAssertTrue(snap.linkedFiles.contains { $0.id == file.id && $0.targetID == childQ.id })
    }

    func testUrgentTasksTop5RankingNearTarget() {
        let today = LocalDay(year: 2027, month: 1, day: 10)
        let now = cal.date(for: today, minutesOfDay: 8 * 60)

        func makeTask(_ title: String, due: LocalDay?, planned: LocalDay? = nil, priority: Bool = false, state: TaskState = .open) -> TaskItem {
            TaskItem(
                id: UUID(), goalID: nil, title: title, details: "",
                dueDay: due, plannedDay: planned, startMinutes: nil, endMinutes: nil,
                state: state, completedAt: nil, isPriority: priority,
                recurrenceID: nil, originalOccurrenceDay: nil, isSkipped: false,
                sortOrder: 0, createdAt: now, updatedAt: now
            )
        }

        let tasks = [
            makeTask("Done overdue", due: LocalDay(year: 2027, month: 1, day: 1), state: .done),
            makeTask("Due in 20d", due: LocalDay(year: 2027, month: 1, day: 30)),
            makeTask("Due in 2d", due: LocalDay(year: 2027, month: 1, day: 12)),
            makeTask("Overdue 5d", due: LocalDay(year: 2027, month: 1, day: 5)),
            makeTask("Overdue 1d", due: LocalDay(year: 2027, month: 1, day: 9)),
            makeTask("Due today", due: today),
            makeTask("Priority no due", due: nil, priority: true),
            makeTask("Planned tomorrow", due: nil, planned: LocalDay(year: 2027, month: 1, day: 11))
        ]

        let urgent = SchedulingLogic.urgentTasks(today: today, tasks: tasks, limit: 5, calendar: cal)
        XCTAssertEqual(urgent.count, 5)
        XCTAssertEqual(urgent.map(\.title), [
            "Overdue 5d",
            "Overdue 1d",
            "Due today",
            "Due in 2d",
            "Due in 20d"
        ])
    }

    func testSchemaV1ToV3MigrationAndReferenceRoundTrip() async throws {
        let dir = try makeTempDir("v1-v2-library")
        let dirB = try makeTempDir("v2-restore")
        let backupURL = dir.appendingPathComponent("Arah-v2.arahbackup")
        defer {
            try? FileManager.default.removeItem(at: dir)
            try? FileManager.default.removeItem(at: dirB)
        }

        let now = cal.date(for: LocalDay(year: 2027, month: 1, day: 5), minutesOfDay: 10 * 60)
        let rawKey = try SensitiveBytes.random(byteCount: 32)
        let dbURL = dir.appendingPathComponent("legacy-v1.sqlite")
        defer { rawKey.clear() }

        // Seed a v1 database explicitly
        let v1Conn = try SQLCipherConnection.open(url: dbURL, key: .rawKey(rawKey))
        try VaultSchema.applyV1(v1Conn, createdAt: now)
        let g2026ID = UUID()
        let g2027ID = UUID()
        try v1Conn.execute("""
            INSERT INTO goals (id, level, period_start, period_end, title, created_at, updated_at)
            VALUES (?, 'year', '2026-01-01', '2026-12-31', '2026 Client Expansion', ?, ?);
            """, bindings: [.text(g2026ID.uuidString), .text(UTCInstantCoder.encode(now)), .text(UTCInstantCoder.encode(now))])
        try v1Conn.execute("""
            INSERT INTO goals (id, level, period_start, period_end, title, created_at, updated_at)
            VALUES (?, 'year', '2027-01-01', '2027-12-31', '2027 GanoAi Revenue', ?, ?);
            """, bindings: [.text(g2027ID.uuidString), .text(UTCInstantCoder.encode(now)), .text(UTCInstantCoder.encode(now))])
        try v1Conn.execute("""
            INSERT INTO linked_files (id, target_type, target_id, display_name, last_known_path, bookmark_data, note, created_at, updated_at)
            VALUES (?, 'goal', ?, 'Legacy.pdf', '/tmp/Legacy.pdf', ?, '', ?, ?);
            """, bindings: [.text(UUID().uuidString), .text(g2026ID.uuidString), .blob(Data([1, 2])), .text(UTCInstantCoder.encode(now)), .text(UTCInstantCoder.encode(now))])
        XCTAssertEqual(try v1Conn.userVersion(), 1)
        v1Conn.close()

        // Reopen with VaultDatabase (auto-migrates v1 -> v2 -> v3)
        let db = try VaultDatabase.openExisting(url: dbURL, rawKey: rawKey, calendar: cal, clock: FixedClock(now: now))
        let entry = try await db.saveFreeformEntry(Entry(
            id: UUID(), localDay: cal.localDay(from: now), type: .decision, body: "Approved",
            goalIDs: [], createdAt: now, updatedAt: now
        ))
        let gsa = try await db.saveLibraryNote(LibraryNote(
            id: UUID(), title: "Acme Corp — Client GSA", category: "Client GSA",
            body: "Key SLA clauses & annual renewal terms.", isPinned: true,
            goalIDs: [g2026ID, g2027ID], createdAt: now, updatedAt: now
        ), sourceEntryID: entry.id)
        try await db.setReference(entryID: entry.id, noteID: gsa.id, linked: true)
        _ = try await db.saveLinkedFile(LinkedFile(
            id: UUID(), targetType: .libraryNote, targetID: gsa.id,
            displayName: "Acme-GSA-Signed.pdf", lastKnownPath: "/Users/test/OneDrive/Acme-GSA-Signed.pdf",
            bookmarkData: Data([7, 8, 9]), note: "Signed copy", createdAt: now, updatedAt: now
        ))

        let snap = try await db.loadSnapshot(generatingRecurrencesThrough: LocalDay(year: 2027, month: 2, day: 1))
        XCTAssertEqual(snap.metadata.schemaVersion, 3)
        XCTAssertEqual(snap.libraryNotes.count, 1)
        XCTAssertEqual(Set(snap.libraryNotes.first?.goalIDs ?? []), Set([g2026ID, g2027ID]))
        XCTAssertEqual(snap.linkedFiles.count, 2) // Legacy.pdf preserved + Acme-GSA-Signed.pdf

        let searchHits = try await db.search(query: "Client GSA")
        XCTAssertTrue(searchHits.contains { $0.kind == .libraryNote && $0.entityID == gsa.id })

        // Backup & restore verifies Library survives end-to-end
        let pass = try BackupService.validateNewPassphrase("kopi arah 'library' aman!", confirmation: "kopi arah 'library' aman!")
        defer { pass.clear() }
        try await BackupService.exportBackup(from: db, to: backupURL, passphrase: pass)
        await db.close()

        let preview = try BackupService.inspectBackup(url: backupURL, passphrase: pass)
        XCTAssertEqual(preview.libraryNoteCount, 1)
        XCTAssertEqual(preview.linkedFileCount, 2)

        let mgrB = VaultManager(rootDirectory: dirB, keyStore: InMemoryKeyStore(), calendar: cal, clock: FixedClock(now: now))
        _ = try mgrB.restoreIntoNewVault(backupURL: backupURL, passphrase: pass, existingPointer: nil)
        let (_, dbB, keyB) = try mgrB.unlockExistingVault()
        defer { keyB.clear() }
        let snapB = try await dbB.loadSnapshot(generatingRecurrencesThrough: LocalDay(year: 2027, month: 2, day: 1))
        XCTAssertEqual(snapB.entryReferences[entry.id], [gsa.id])
        try await dbB.setReference(entryID: entry.id, noteID: gsa.id, linked: false)
        let unlinked = try await dbB.loadSnapshot(generatingRecurrencesThrough: entry.localDay)
        XCTAssertTrue(unlinked.entryReferences.isEmpty)
        XCTAssertEqual(unlinked.entries.first?.id, entry.id)
        XCTAssertEqual(unlinked.libraryNotes.first?.id, gsa.id)
        await dbB.close()
        XCTAssertEqual(snapB.libraryNotes.count, 1)
        XCTAssertEqual(snapB.libraryNotes.first?.title, "Acme Corp — Client GSA")
        XCTAssertEqual(Set(snapB.libraryNotes.first?.goalIDs ?? []), Set([g2026ID, g2027ID]))
    }
}
