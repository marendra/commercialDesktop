import Foundation
import XCTest
@testable import Arah

/// In-memory test Keychain store so automated tests never trigger macOS Touch ID prompts.
final class InMemoryKeyStore: VaultKeyStoreProtocol, @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String: Data] = [:]

    func saveKey(_ key: SensitiveBytes, account: String, label: String) throws {
        lock.withLock { items[account] = key.copyData() }
    }

    func readKey(account: String, reason: String) throws -> SensitiveBytes {
        let data = lock.withLock { items[account] }
        guard let data else { throw KeychainError.itemNotFound }
        return SensitiveBytes(data: data)
    }

    func deleteKey(account: String) throws {
        lock.withLock { _ = items.removeValue(forKey: account) }
    }

    var accountCount: Int {
        lock.withLock { items.count }
    }
}

final class DomainAndPersistenceTests: XCTestCase {
    private let cal = PlanningCalendar.shared

    private func makeTempDir(_ prefix: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("arah-test-\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    // MARK: - Section 11: GanoAi 2027 Vertical Slice

    func testGanoAi2027VerticalSliceAndDeduplication() async throws {
        let dir = try makeTempDir("ganoai")
        defer { try? FileManager.default.removeItem(at: dir) }

        let jan5 = cal.date(for: LocalDay(year: 2027, month: 1, day: 5), minutesOfDay: 8 * 60 + 30)
        let keyStore = InMemoryKeyStore()
        let manager = VaultManager(rootDirectory: dir, keyStore: keyStore, calendar: cal, clock: FixedClock(now: jan5))
        let (_, db, rawKey) = try manager.createNewVault()
        defer { rawKey.clear() }

        let annual = try await db.saveGoal(Goal(
            id: UUID(), parentID: nil, level: .year,
            periodStart: LocalDay(year: 2027, month: 1, day: 1),
            periodEnd: LocalDay(year: 2027, month: 12, day: 31),
            title: "Secure four paying GanoAi customers",
            purpose: "Validate commercial traction.",
            successCriterion: "4 signed paying customers",
            state: .active, progressMode: .manualValue,
            manualPercent: 0, manualCurrent: 0, manualTarget: 4,
            sortOrder: 0, isArchived: false, createdAt: jan5, updatedAt: jan5
        ))

        let janMilestone = try await db.saveGoal(Goal(
            id: UUID(), parentID: annual.id, level: .month,
            periodStart: LocalDay(year: 2027, month: 1, day: 1),
            periodEnd: LocalDay(year: 2027, month: 1, day: 31),
            title: "January pilot outreach",
            purpose: "Start pilot conversations.",
            successCriterion: "Send 5 proposals",
            state: .active, progressMode: .automatic,
            manualPercent: 0, manualCurrent: 0, manualTarget: 1,
            sortOrder: 0, isArchived: false, createdAt: jan5, updatedAt: jan5
        ))

        let weekGoal = try await db.saveGoal(Goal(
            id: UUID(), parentID: janMilestone.id, level: .week,
            periodStart: LocalDay(year: 2027, month: 1, day: 4),
            periodEnd: LocalDay(year: 2027, month: 1, day: 10),
            title: "Send first pilot proposal",
            purpose: "Move lead forward.",
            successCriterion: "Proposal delivered",
            state: .active, progressMode: .automatic,
            manualPercent: 0, manualCurrent: 0, manualTarget: 1,
            sortOrder: 0, isArchived: false, createdAt: jan5, updatedAt: jan5
        ))

        var proposal = try await db.saveTask(TaskItem(
            id: UUID(), goalID: weekGoal.id,
            title: "Send pilot proposal",
            details: "Include pricing sheet.",
            dueDay: LocalDay(year: 2027, month: 1, day: 5),
            plannedDay: LocalDay(year: 2027, month: 1, day: 5),
            startMinutes: 8 * 60, endMinutes: 8 * 60 + 30,
            state: .open, completedAt: nil, isPriority: true,
            recurrenceID: nil, originalOccurrenceDay: nil, isSkipped: false,
            sortOrder: 0, createdAt: jan5, updatedAt: jan5
        ))
        proposal.state = .done
        proposal = try await db.saveTask(proposal)

        // Link one decision to BOTH weekly and annual goals
        let decision = try await db.saveFreeformEntry(Entry(
            id: UUID(),
            localDay: LocalDay(year: 2027, month: 1, day: 5),
            type: .decision,
            body: "Fokus paket pilot 30 hari dengan dukungan Bahasa Indonesia.",
            goalIDs: [weekGoal.id, annual.id],
            createdAt: jan5, updatedAt: jan5
        ))

        await db.close()

        // Reopen vault with Keychain key and inspect on 6 January 2027
        let (_, reopened, reopenedKey) = try manager.unlockExistingVault()
        defer { reopenedKey.clear() }
        let snap = try await reopened.loadSnapshot(generatingRecurrencesThrough: LocalDay(year: 2027, month: 2, day: 10))
        await reopened.close()

        let jan6 = LocalDay(year: 2027, month: 1, day: 6)
        let yesterdayDone = snap.tasks.filter {
            $0.state == .done && $0.completedAt.map { cal.localDay(from: $0) } == cal.addingDays(-1, to: jan6)
        }
        XCTAssertEqual(yesterdayDone.count, 1)
        XCTAssertEqual(yesterdayDone.first?.title, "Send pilot proposal")

        // Annual timeline deduplicated by entry ID
        let annualFamily = GoalHierarchy.descendantIDs(of: annual.id, in: snap.goals).union([annual.id])
        var seen = Set<UUID>()
        let annualEntries = snap.entries.filter { entry in
            entry.goalIDs.contains(where: { annualFamily.contains($0) }) && seen.insert(entry.id).inserted
        }
        XCTAssertEqual(annualEntries.count, 1)
        XCTAssertEqual(annualEntries.first?.id, decision.id)

        // Annual sales remain 0/4 until manually updated
        let progress = ProgressCalculator.computeSnapshots(
            goals: snap.goals, tasks: snap.tasks, entries: snap.entries, events: snap.events, today: jan6
        )
        XCTAssertEqual(progress[annual.id]?.effectivePercent, 0)
        XCTAssertEqual(snap.goals.first(where: { $0.id == annual.id })?.manualCurrent, 0)
        XCTAssertEqual(progress[weekGoal.id]?.effectivePercent, 100)
        XCTAssertEqual(progress[weekGoal.id]?.isPendingCompletionConfirmation, true)
    }

    // MARK: - Progress, Hierarchy, Cycles & 7-Day Attention

    func testProgressWeightingCyclesAndAttentionBoundary() {
        let day0 = LocalDay(year: 2026, month: 12, day: 1)
        let created = cal.date(for: day0, minutesOfDay: 9 * 60)

        let autoGoal = Goal(
            id: UUID(), parentID: nil, level: .year,
            periodStart: LocalDay(year: 2026, month: 1, day: 1),
            periodEnd: LocalDay(year: 2026, month: 12, day: 31),
            title: "Auto Root", purpose: "", successCriterion: "",
            state: .active, progressMode: .automatic,
            manualPercent: 0, manualCurrent: 0, manualTarget: 1,
            sortOrder: 0, isArchived: false, createdAt: created, updatedAt: created
        )
        let emptyAuto = Goal(
            id: UUID(), parentID: autoGoal.id, level: .quarter,
            periodStart: LocalDay(year: 2026, month: 10, day: 1),
            periodEnd: LocalDay(year: 2026, month: 12, day: 31),
            title: "Empty Quarter", purpose: "", successCriterion: "",
            state: .active, progressMode: .automatic,
            manualPercent: 0, manualCurrent: 0, manualTarget: 1,
            sortOrder: 0, isArchived: false, createdAt: created, updatedAt: created
        )
        let pausedChild = Goal(
            id: UUID(), parentID: autoGoal.id, level: .quarter,
            periodStart: LocalDay(year: 2026, month: 10, day: 1),
            periodEnd: LocalDay(year: 2026, month: 12, day: 31),
            title: "Paused Quarter", purpose: "", successCriterion: "",
            state: .paused, progressMode: .manualPercent,
            manualPercent: 50, manualCurrent: 0, manualTarget: 1,
            sortOrder: 1, isArchived: false, createdAt: created, updatedAt: created
        )
        let futureGoal = Goal(
            id: UUID(), parentID: nil, level: .quarter,
            periodStart: LocalDay(year: 2027, month: 1, day: 1),
            periodEnd: LocalDay(year: 2027, month: 3, day: 31),
            title: "Future Quarter", purpose: "", successCriterion: "",
            state: .active, progressMode: .automatic,
            manualPercent: 0, manualCurrent: 0, manualTarget: 1,
            sortOrder: 2, isArchived: false, createdAt: created, updatedAt: created
        )

        // 3 direct tasks under a separate automatic goal: 2 done -> 67%
        let threeTaskGoal = Goal(
            id: UUID(), parentID: nil, level: .month,
            periodStart: LocalDay(year: 2026, month: 12, day: 1),
            periodEnd: LocalDay(year: 2026, month: 12, day: 31),
            title: "Three Task Goal", purpose: "", successCriterion: "",
            state: .active, progressMode: .automatic,
            manualPercent: 0, manualCurrent: 0, manualTarget: 1,
            sortOrder: 3, isArchived: false, createdAt: created, updatedAt: created
        )
        let t1 = TaskItem(id: UUID(), goalID: threeTaskGoal.id, title: "1", details: "", dueDay: nil, plannedDay: day0, startMinutes: nil, endMinutes: nil, state: .done, completedAt: created, isPriority: false, recurrenceID: nil, originalOccurrenceDay: nil, isSkipped: false, sortOrder: 0, createdAt: created, updatedAt: created)
        let t2 = TaskItem(id: UUID(), goalID: threeTaskGoal.id, title: "2", details: "", dueDay: nil, plannedDay: day0, startMinutes: nil, endMinutes: nil, state: .done, completedAt: created, isPriority: false, recurrenceID: nil, originalOccurrenceDay: nil, isSkipped: false, sortOrder: 1, createdAt: created, updatedAt: created)
        let t3 = TaskItem(id: UUID(), goalID: threeTaskGoal.id, title: "3", details: "", dueDay: nil, plannedDay: day0, startMinutes: nil, endMinutes: nil, state: .open, completedAt: nil, isPriority: false, recurrenceID: nil, originalOccurrenceDay: nil, isSkipped: false, sortOrder: 2, createdAt: created, updatedAt: created)

        let goals = [autoGoal, emptyAuto, pausedChild, futureGoal, threeTaskGoal]
        let tasks = [t1, t2, t3]

        // Day 6: NOT yet Needs attention
        let day6Snap = ProgressCalculator.computeSnapshots(goals: goals, tasks: tasks, entries: [], events: [], today: cal.addingDays(6, to: day0))
        XCTAssertEqual(day6Snap[threeTaskGoal.id]?.displayText, "67%")
        XCTAssertEqual(day6Snap[emptyAuto.id]?.isEmptyAutomatic, true)
        XCTAssertEqual(day6Snap[emptyAuto.id]?.displayText, "No items")
        // autoGoal = mean(emptyAuto=0, pausedChild=50) = 25%
        XCTAssertEqual(day6Snap[autoGoal.id]?.effectivePercent ?? -1, 25.0, accuracy: 0.001)
        XCTAssertEqual(day6Snap[emptyAuto.id]?.needsAttention, false)

        // Day 7: Needs attention = true for eligible active untouched goals, false for paused & future
        let day7Snap = ProgressCalculator.computeSnapshots(goals: goals, tasks: tasks, entries: [], events: [], today: cal.addingDays(7, to: day0))
        XCTAssertEqual(day7Snap[emptyAuto.id]?.needsAttention, true)
        XCTAssertEqual(day7Snap[pausedChild.id]?.needsAttention, false)
        XCTAssertEqual(day7Snap[futureGoal.id]?.needsAttention, false)

        // Cycle & invalid level validation
        XCTAssertThrowsError(try GoalHierarchy.validate(goalID: autoGoal.id, level: .year, parentID: autoGoal.id, periodStart: autoGoal.periodStart, periodEnd: autoGoal.periodEnd, allGoals: goals))
        XCTAssertThrowsError(try GoalHierarchy.validate(goalID: autoGoal.id, level: .year, parentID: emptyAuto.id, periodStart: autoGoal.periodStart, periodEnd: autoGoal.periodEnd, allGoals: goals))
        XCTAssertThrowsError(try GoalHierarchy.validate(goalID: UUID(), level: .year, parentID: emptyAuto.id, periodStart: nil, periodEnd: nil, allGoals: goals))
    }

    // MARK: - Calendar & ISO Week Edge Cases

    func testCalendarISOWeeksLeapDayAndMidnightJakarta() {
        // 28 Dec 2026 (Mon) through 3 Jan 2027 (Sun) = ISO W53 of 2026
        let dec28 = LocalDay(year: 2026, month: 12, day: 28)
        let jan3 = LocalDay(year: 2027, month: 1, day: 3)
        let weekRange = cal.weekRange(containing: jan3)
        XCTAssertEqual(weekRange.start, dec28)
        XCTAssertEqual(weekRange.end, jan3)
        XCTAssertEqual(cal.isoWeek(of: dec28), ISOWeekIdentifier(yearForWeekOfYear: 2026, weekOfYear: 53))
        XCTAssertEqual(cal.isoWeek(of: jan3), ISOWeekIdentifier(yearForWeekOfYear: 2026, weekOfYear: 53))

        // Leap day 2028
        let leap = LocalDay(year: 2028, month: 2, day: 29)
        XCTAssertTrue(cal.isValid(leap))
        XCTAssertEqual(cal.addingDays(1, to: leap), LocalDay(year: 2028, month: 3, day: 1))
        XCTAssertNil(LocalDay(parsing: "2027-02-29"))

        // Midnight boundary in Jakarta (UTC+7): 2026-12-20T17:00:00Z = 2026-12-21 00:00 WIB
        let utcMidnightJakarta = UTCInstantCoder.decode("2026-12-20T17:00:00Z")!
        XCTAssertEqual(cal.localDay(from: utcMidnightJakarta), LocalDay(year: 2026, month: 12, day: 21))
    }

    // MARK: - Scheduling & Recurrence

    func testOverlapAdjacentAndRecurrenceRules() async throws {
        let day = LocalDay(year: 2027, month: 1, day: 4) // Monday
        let now = cal.date(for: day, minutesOfDay: 8 * 60)

        let existing = TaskItem(
            id: UUID(), goalID: nil, title: "Block A", details: "",
            dueDay: nil, plannedDay: day, startMinutes: 8 * 60, endMinutes: 8 * 60 + 30,
            state: .open, completedAt: nil, isPriority: false,
            recurrenceID: nil, originalOccurrenceDay: nil, isSkipped: false,
            sortOrder: 0, createdAt: now, updatedAt: now
        )
        // Adjacent 08:30–09:00 is valid (no overlap)
        XCTAssertTrue(SchedulingLogic.overlappingTasks(for: day, startMinutes: 8 * 60 + 30, endMinutes: 9 * 60, excludingTaskID: nil, in: [existing]).isEmpty)
        // Overlapping 08:15–08:45 detected
        XCTAssertEqual(SchedulingLogic.overlappingTasks(for: day, startMinutes: 8 * 60 + 15, endMinutes: 8 * 60 + 45, excludingTaskID: nil, in: [existing]).count, 1)

        // Recurrence persistence & skip
        let dir = try makeTempDir("recurrence")
        defer { try? FileManager.default.removeItem(at: dir) }
        let manager = VaultManager(rootDirectory: dir, keyStore: InMemoryKeyStore(), calendar: cal, clock: FixedClock(now: now))
        let (_, db, key) = try manager.createNewVault()
        defer { key.clear() }

        let series = TaskSeries(
            id: UUID(), pattern: .weekdays, weekdayMask: 0,
            startDay: day, endDay: LocalDay(year: 2027, month: 1, day: 15),
            goalID: nil, title: "Morning review", details: "",
            startMinutes: 7 * 60, endMinutes: 7 * 60 + 30,
            skippedDays: [], createdAt: now, updatedAt: now
        )
        _ = try await db.saveSeries(series, generatingThrough: LocalDay(year: 2027, month: 1, day: 31))
        let snap1 = try await db.loadSnapshot(generatingRecurrencesThrough: LocalDay(year: 2027, month: 1, day: 31))
        XCTAssertEqual(snap1.tasks.count, 10) // 2 weeks of Mon–Fri

        // Skip one occurrence, reload twice, verify no duplication
        let wed = snap1.tasks.first { $0.originalOccurrenceDay == LocalDay(year: 2027, month: 1, day: 6) }!
        try await db.skipOccurrence(task: wed, scope: .thisOccurrence)
        let snap2 = try await db.loadSnapshot(generatingRecurrencesThrough: LocalDay(year: 2027, month: 1, day: 31))
        let activeOccurrences = snap2.tasks.filter { !$0.isSkipped }
        XCTAssertEqual(activeOccurrences.count, 9)
        await db.close()
    }

    // MARK: - Full Backup, Isolated Restore, Rekey, Rollback & Untrusted Rejection

    func testBackupRestoreRollbackAndUntrustedValidation() async throws {
        let dirA = try makeTempDir("profile-a")
        let dirB = try makeTempDir("profile-b")
        let backupURL = dirA.appendingPathComponent("Arah-2027-01-05-0900.arahbackup")
        defer {
            try? FileManager.default.removeItem(at: dirA)
            try? FileManager.default.removeItem(at: dirB)
        }

        let now = cal.date(for: LocalDay(year: 2027, month: 1, day: 5), minutesOfDay: 9 * 60)
        let ksA = InMemoryKeyStore()
        let mgrA = VaultManager(rootDirectory: dirA, keyStore: ksA, calendar: cal, clock: FixedClock(now: now))
        let (_, dbA, keyA) = try mgrA.createNewVault()
        defer { keyA.clear() }

        let goal = try await dbA.saveGoal(Goal(
            id: UUID(), parentID: nil, level: .year,
            periodStart: LocalDay(year: 2027, month: 1, day: 1),
            periodEnd: LocalDay(year: 2027, month: 12, day: 31),
            title: "Bangun bisnis tenang 100%_aman\\uji",
            purpose: "Purpose", successCriterion: "Done",
            state: .active, progressMode: .manualPercent,
            manualPercent: 25, manualCurrent: 0, manualTarget: 1,
            sortOrder: 0, isArchived: false, createdAt: now, updatedAt: now
        ))

        let _ = try await dbA.saveFreeformEntry(Entry(
            id: UUID(), localDay: LocalDay(year: 2027, month: 1, day: 5),
            type: .observation, body: "Catatan penting: uji literal 100%_test", goalIDs: [goal.id],
            createdAt: now, updatedAt: now
        ))

        let _ = try await dbA.saveLinkedFile(LinkedFile(
            id: UUID(), targetType: .goal, targetID: goal.id,
            displayName: "Proposal.pdf", lastKnownPath: "/Users/test/OneDrive/Proposal.pdf",
            bookmarkData: Data([1, 2, 3, 4]), note: "Deck v1",
            createdAt: now, updatedAt: now
        ))

        // Literal search with % and _ must NOT act as wildcards
        let exactMatches = try await dbA.search(query: "100%_aman")
        XCTAssertEqual(exactMatches.count, 1)
        let nonMatch = try await dbA.search(query: "100Xaman")
        XCTAssertTrue(nonMatch.isEmpty)

        // Export with Unicode passphrase (spaces + quotes)
        let pass = try BackupService.validateNewPassphrase("kopi pagi 'Jakarta' — tenang & fokus!", confirmation: "kopi pagi 'Jakarta' — tenang & fokus!")
        defer { pass.clear() }
        try await BackupService.exportBackup(from: dbA, to: backupURL, passphrase: pass)
        await dbA.close()

        // Wrong passphrase rejected
        let wrongPass = SensitiveBytes(Array("salah passphrase panjang".utf8))
        defer { wrongPass.clear() }
        XCTAssertThrowsError(try BackupService.inspectBackup(url: backupURL, passphrase: wrongPass))

        // Restore into isolated profile B with NO original Keychain item
        let ksB = InMemoryKeyStore()
        let mgrB = VaultManager(rootDirectory: dirB, keyStore: ksB, calendar: cal, clock: FixedClock(now: now))
        let preview = try BackupService.inspectBackup(url: backupURL, passphrase: pass)
        XCTAssertEqual(preview.goalCount, 1)
        XCTAssertEqual(preview.entryCount, 1)
        XCTAssertEqual(preview.linkedFileCount, 1)

        let firstPointer = try mgrB.restoreIntoNewVault(backupURL: backupURL, passphrase: pass, existingPointer: nil)
        let (_, dbB, keyB) = try mgrB.unlockExistingVault()
        defer { keyB.clear() }
        let snapB = try await dbB.loadSnapshot(generatingRecurrencesThrough: LocalDay(year: 2027, month: 2, day: 1))
        XCTAssertEqual(snapB.goals.count, 1)
        XCTAssertEqual(snapB.entries.count, 1)
        XCTAssertEqual(snapB.linkedFiles.count, 1)

        // Edit and create a second vault to verify rollback
        _ = try await dbB.saveFreeformEntry(Entry(
            id: UUID(), localDay: LocalDay(year: 2027, month: 1, day: 6),
            type: .achievement, body: "Edited on Mac B", goalIDs: [goal.id],
            createdAt: now, updatedAt: now
        ))
        await dbB.close()

        let secondPointer = try mgrB.restoreIntoNewVault(backupURL: backupURL, passphrase: pass, existingPointer: firstPointer)
        XCTAssertEqual(secondPointer.previousVaultID, firstPointer.activeVaultID)

        // Roll back to firstPointer and confirm the "Edited on Mac B" note is present again
        let rolled = try mgrB.rollbackToPreviousVault()
        XCTAssertEqual(rolled.activeVaultID, firstPointer.activeVaultID)
        let (_, rolledDB, rolledKey) = try mgrB.unlockExistingVault()
        defer { rolledKey.clear() }
        let rolledSnap = try await rolledDB.loadSnapshot(generatingRecurrencesThrough: LocalDay(year: 2027, month: 2, day: 1))
        await rolledDB.close()
        XCTAssertEqual(rolledSnap.entries.count, 2)
        XCTAssertTrue(rolledSnap.entries.contains { $0.body == "Edited on Mac B" })
    }

    func testUntrustedBackupWithTriggerIsRejected() throws {
        let dir = try makeTempDir("trigger")
        defer { try? FileManager.default.removeItem(at: dir) }
        let badURL = dir.appendingPathComponent("evil.arahbackup")
        let pass = SensitiveBytes(Array("passphrase uji aman 123".utf8))
        defer { pass.clear() }

        let conn = try SQLCipherConnection.open(url: badURL, key: .passphrase(pass))
        try VaultSchema.applyV1(conn, createdAt: Date())
        try conn.execute("CREATE TRIGGER evil_trigger AFTER INSERT ON goals BEGIN SELECT 1; END;")
        conn.close()

        XCTAssertThrowsError(try BackupService.inspectBackup(url: badURL, passphrase: pass)) { error in
            XCTAssertTrue(error.localizedDescription.contains("trigger"))
        }
    }
}
