import Foundation
import XCTest
@testable import Arah

final class MutableClock: PlanningClock, @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date

    init(_ date: Date) {
        self.current = date
    }

    var now: Date {
        get { lock.withLock { current } }
        set { lock.withLock { current = newValue } }
    }
}

@MainActor
final class ReviewRegressionTests: XCTestCase {
    private let cal = PlanningCalendar.shared

    private func makeTempDir(_ prefix: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("arah-review-\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    // Finding 1: Lock immediately hides workspace and dismisses ALL sensitive sheets before awaiting DB close.
    func testLockImmediatelyHidesWorkspaceAndDismissesSensitiveSheets() async throws {
        let dir = try makeTempDir("lock-hide")
        defer { try? FileManager.default.removeItem(at: dir) }

        let now = cal.date(for: LocalDay(year: 2027, month: 1, day: 5), minutesOfDay: 8 * 60)
        let manager = VaultManager(rootDirectory: dir, keyStore: InMemoryKeyStore(), calendar: cal, clock: FixedClock(now: now))
        let (ptr, db, key) = try manager.createNewVault()
        let store = AppStore(vaultManager: manager, calendar: cal, clock: FixedClock(now: now))
        await store.completeUnlock(pointer: ptr, database: db, rawKey: key, targetGeneration: 1)

        // Open every sensitive sheet
        store.showQuickFind = true
        store.showNewTaskSheet = true
        store.showNewNoteSheet = true
        store.showNewLibraryNoteSheet = true
        store.showNewGoalSheet = true
        store.showExportBackupSheet = true
        store.updateDraft(day: LocalDay(year: 2027, month: 1, day: 5), type: .morningPriority, body: "Private thought", goalIDs: [])

        let lockTask = Task { await store.lock() }
        // Yield once so lock() runs its synchronous preamble
        await Task.yield()

        XCTAssertEqual(store.authState, .locked)
        XCTAssertFalse(store.showQuickFind)
        XCTAssertFalse(store.showNewTaskSheet)
        XCTAssertFalse(store.showNewNoteSheet)
        XCTAssertFalse(store.showNewLibraryNoteSheet)
        XCTAssertFalse(store.showNewGoalSheet)
        XCTAssertFalse(store.showExportBackupSheet)
        XCTAssertTrue(store.drafts.isEmpty)

        await lockTask.value
    }

    // Finding 2: Immediate termination flush persists debounced edits typed <400ms earlier.
    func testImmediateFlushForTerminationPersistsDebouncedDraft() async throws {
        let dir = try makeTempDir("quit-flush")
        defer { try? FileManager.default.removeItem(at: dir) }

        let day = LocalDay(year: 2027, month: 1, day: 6)
        let now = cal.date(for: day, minutesOfDay: 7 * 60)
        let manager = VaultManager(rootDirectory: dir, keyStore: InMemoryKeyStore(), calendar: cal, clock: FixedClock(now: now))
        let (ptr, db, key) = try manager.createNewVault()
        let store = AppStore(vaultManager: manager, calendar: cal, clock: FixedClock(now: now))
        await store.completeUnlock(pointer: ptr, database: db, rawKey: key, targetGeneration: 1)

        // Type rapidly and immediately simulate ⌘Q BEFORE the 400ms debounce timer fires
        store.updateDraft(day: day, type: .morningAchieved, body: "First keystroke", goalIDs: [])
        store.updateDraft(day: day, type: .morningAchieved, body: "Final words before Cmd+Q — selesai!", goalIDs: [])
        let ok = await store.flushDraftsForTermination()
        XCTAssertTrue(ok)
        XCTAssertEqual(store.saveStatus, .saved)
        await store.lock()

        // Reopen vault and confirm exact final text survived
        let (_, reopened, rKey) = try manager.unlockExistingVault()
        defer { rKey.clear() }
        let snap = try await reopened.loadSnapshot(generatingRecurrencesThrough: cal.addingDays(30, to: day))
        await reopened.close()

        XCTAssertEqual(snap.entries.count, 1)
        XCTAssertEqual(snap.entries.first?.body, "Final words before Cmd+Q — selesai!")
    }

    // Finding 3: Failed drafts stay scoped to their originating vault ID and never leak into another vault.
    func testFailedDraftsAreScopedToOriginatingVault() async throws {
        let dirA = try makeTempDir("vault-a")
        let dirB = try makeTempDir("vault-b")
        defer {
            try? FileManager.default.removeItem(at: dirA)
            try? FileManager.default.removeItem(at: dirB)
        }

        let day = LocalDay(year: 2027, month: 1, day: 7)
        let now = cal.date(for: day, minutesOfDay: 8 * 60)
        let mgrA = VaultManager(rootDirectory: dirA, keyStore: InMemoryKeyStore(), calendar: cal, clock: FixedClock(now: now))
        let mgrB = VaultManager(rootDirectory: dirB, keyStore: InMemoryKeyStore(), calendar: cal, clock: FixedClock(now: now))
        let (ptrA, dbA, keyA) = try mgrA.createNewVault()
        let (ptrB, dbB, keyB) = try mgrB.createNewVault()

        let store = AppStore(vaultManager: mgrA, calendar: cal, clock: FixedClock(now: now))
        await store.completeUnlock(pointer: ptrA, database: dbA, rawKey: keyA, targetGeneration: 1)

        // Force a real write failure on Vault A by closing its underlying SQLCipher connection
        store.updateDraft(day: day, type: .morningPriority, body: "Vault A secret draft", goalIDs: [])
        await dbA.close()
        await store.lock()

        XCTAssertEqual(store.retainedFailedDraftCount(for: ptrA.activeVaultID), 1)
        XCTAssertEqual(store.retainedFailedDraftCount(for: ptrB.activeVaultID), 0)

        // Unlock Vault B — Vault A's failed draft MUST NOT appear in Vault B!
        await store.completeUnlock(pointer: ptrB, database: dbB, rawKey: keyB, targetGeneration: 2)
        XCTAssertTrue(store.drafts.isEmpty)
        XCTAssertEqual(store.draft(for: day, type: .morningPriority).body, "")
        XCTAssertEqual(store.saveStatus, .saved)
        await store.lock()

        // Re-unlock Vault A — Vault A's draft MUST still be recoverable in memory!
        let (rePtrA, reDBA, reKeyA) = try mgrA.unlockExistingVault()
        await store.completeUnlock(pointer: rePtrA, database: reDBA, rawKey: reKeyA, targetGeneration: 3)
        XCTAssertEqual(store.draft(for: day, type: .morningPriority).body, "Vault A secret draft")
        if case .failed = store.saveStatus {
            // Expected!
        } else {
            XCTFail("Expected SaveStatus.failed after restoring Vault A's unsaved draft")
        }
        await store.lock()
    }

    // Finding 4: Unlock refreshes Asia/Jakarta planning date overnight while preserving explicit historical edits.
    func testUnlockRefreshesJakartaDateAndPreservesHistoricalDay() async throws {
        let dir = try makeTempDir("midnight-unlock")
        defer { try? FileManager.default.removeItem(at: dir) }

        let beforeMidnight = cal.date(for: LocalDay(year: 2026, month: 12, day: 20), minutesOfDay: 23 * 60 + 50)
        let afterMidnight = cal.date(for: LocalDay(year: 2026, month: 12, day: 21), minutesOfDay: 6 * 60 + 15)
        let clock = MutableClock(beforeMidnight)
        let manager = VaultManager(rootDirectory: dir, keyStore: InMemoryKeyStore(), calendar: cal, clock: clock)
        let (ptr, db, key) = try manager.createNewVault()

        let store = AppStore(vaultManager: manager, calendar: cal, clock: clock)
        await store.completeUnlock(pointer: ptr, database: db, rawKey: key, targetGeneration: 1)
        XCTAssertEqual(store.todayDay, LocalDay(year: 2026, month: 12, day: 20))
        XCTAssertEqual(store.selectedDay, LocalDay(year: 2026, month: 12, day: 20))

        // Lock before midnight, advance past midnight WIB, unlock -> both todayDay and selectedDay advance
        await store.lock()
        clock.now = afterMidnight
        let (p2, db2, k2) = try manager.unlockExistingVault()
        await store.completeUnlock(pointer: p2, database: db2, rawKey: k2, targetGeneration: 2)
        XCTAssertEqual(store.todayDay, LocalDay(year: 2026, month: 12, day: 21))
        XCTAssertEqual(store.selectedDay, LocalDay(year: 2026, month: 12, day: 21))

        // Now deliberately view a historical date and advance clock another day -> historical selection preserved
        let historical = LocalDay(year: 2026, month: 12, day: 10)
        store.selectedDay = historical
        await store.lock()
        clock.now = cal.date(for: LocalDay(year: 2026, month: 12, day: 22), minutesOfDay: 6 * 60)
        let (p3, db3, k3) = try manager.unlockExistingVault()
        await store.completeUnlock(pointer: p3, database: db3, rawKey: k3, targetGeneration: 3)
        XCTAssertEqual(store.todayDay, LocalDay(year: 2026, month: 12, day: 22))
        XCTAssertEqual(store.selectedDay, historical)
        await store.lock()
    }

    // Finding 5: Journal & Library save paths throw real errors on failure rather than silently swallowing them.
    func testJournalAndLibrarySavePropagateErrors() async throws {
        let dir = try makeTempDir("editor-errors")
        defer { try? FileManager.default.removeItem(at: dir) }

        let now = cal.date(for: LocalDay(year: 2027, month: 1, day: 5), minutesOfDay: 9 * 60)
        let manager = VaultManager(rootDirectory: dir, keyStore: InMemoryKeyStore(), calendar: cal, clock: FixedClock(now: now))
        let (ptr, db, key) = try manager.createNewVault()
        let store = AppStore(vaultManager: manager, calendar: cal, clock: FixedClock(now: now))
        await store.completeUnlock(pointer: ptr, database: db, rawKey: key, targetGeneration: 1)

        // Blank library title throws validation error
        do {
            _ = try await store.saveLibraryNote(LibraryNote(
                id: UUID(), title: "   ", category: "Client GSA",
                body: "Body", isPinned: false, goalIDs: [], createdAt: now, updatedAt: now
            ))
            XCTFail("Expected empty title error")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("title"))
        }

        // Closed DB throws real SQLCipherError for both freeform entry and library note saves
        await db.close()
        do {
            try await store.saveFreeformEntry(Entry(
                id: UUID(), localDay: LocalDay(year: 2027, month: 1, day: 5),
                type: .observation, body: "Will fail", goalIDs: [], createdAt: now, updatedAt: now
            ))
            XCTFail("Expected databaseClosed error for journal entry")
        } catch {
            // Expected!
        }

        do {
            try await store.saveLibraryNote(LibraryNote(
                id: UUID(), title: "Will Fail", category: "Client GSA",
                body: "Body", isPinned: false, goalIDs: [], createdAt: now, updatedAt: now
            ))
            XCTFail("Expected databaseClosed error for library note")
        } catch {
            // Expected!
        }

        await store.lock()
    }

    // MARK: - REVIEW_2 Regression Tests

    // REVIEW_2 #1: Quitting while locked reports retained failed drafts and waits for lock teardown.
    func testTerminationCheckWhileLockedReportsRetainedFailedDrafts() async throws {
        let dir = try makeTempDir("r2-locked-quit")
        defer { try? FileManager.default.removeItem(at: dir) }

        let day = LocalDay(year: 2027, month: 1, day: 8)
        let now = cal.date(for: day, minutesOfDay: 8 * 60)
        let mgr = VaultManager(rootDirectory: dir, keyStore: InMemoryKeyStore(), calendar: cal, clock: FixedClock(now: now))
        let (ptr, db, key) = try mgr.createNewVault()
        let store = AppStore(vaultManager: mgr, calendar: cal, clock: FixedClock(now: now))
        await store.completeUnlock(pointer: ptr, database: db, rawKey: key, targetGeneration: 1)

        // Force a failed write on lock
        store.updateDraft(day: day, type: .morningAchieved, body: "Must not vanish on locked quit", goalIDs: [])
        await db.close()
        await store.lock()

        XCTAssertEqual(store.authState, .locked)
        XCTAssertTrue(store.hasAnyRetainedUnsavedDrafts)
        let safeToQuit = await store.flushDraftsForTermination()
        XCTAssertFalse(safeToQuit)
    }

    // REVIEW_2 #2 & #4: Journal & Library drafts survive navigation, show .unsaved, and stay vault-scoped across lock.
    func testJournalAndLibraryDraftsSurviveNavigationAndLockVaultScoped() async throws {
        let dirA = try makeTempDir("r2-vault-a")
        let dirB = try makeTempDir("r2-vault-b")
        defer {
            try? FileManager.default.removeItem(at: dirA)
            try? FileManager.default.removeItem(at: dirB)
        }

        let day = LocalDay(year: 2027, month: 1, day: 9)
        let now = cal.date(for: day, minutesOfDay: 9 * 60)
        let mgrA = VaultManager(rootDirectory: dirA, keyStore: InMemoryKeyStore(), calendar: cal, clock: FixedClock(now: now))
        let mgrB = VaultManager(rootDirectory: dirB, keyStore: InMemoryKeyStore(), calendar: cal, clock: FixedClock(now: now))
        let (ptrA, dbA, keyA) = try mgrA.createNewVault()
        let (ptrB, dbB, keyB) = try mgrB.createNewVault()

        let store = AppStore(vaultManager: mgrA, calendar: cal, clock: FixedClock(now: now))
        await store.completeUnlock(pointer: ptrA, database: dbA, rawKey: keyA, targetGeneration: 1)

        let entry = try await dbA.saveFreeformEntry(Entry(
            id: UUID(), localDay: day, type: .decision,
            body: "Original decision", goalIDs: [], createdAt: now, updatedAt: now
        ))
        let libNote = try await dbA.saveLibraryNote(LibraryNote(
            id: UUID(), title: "Original GSA", category: "Client GSA",
            body: "Original clause", isPinned: false, goalIDs: [], createdAt: now, updatedAt: now
        ))
        await store.reloadAllData()

        // Edit both in AppStore without saving yet
        store.updateJournalDraft(entry: entry, body: "Edited decision", goalIDs: [])
        store.updateLibraryDraft(note: libNote, title: "Updated GSA", category: "Client GSA", body: "Updated clause", isPinned: true, goalIDs: [])
        XCTAssertEqual(store.journalSaveStatus(for: entry.id), .unsaved)
        XCTAssertEqual(store.librarySaveStatus(for: libNote.id), .unsaved)

        // Switch away to Dashboard and back -> drafts remain intact
        store.selectedSection = .dashboard
        store.selectedSection = .journal
        XCTAssertEqual(store.journalDraft(for: entry).body, "Edited decision")
        XCTAssertEqual(store.libraryDraft(for: libNote).body, "Updated clause")

        // Lock Vault A -> Unlock Vault B -> ZERO drafts leak
        await store.lock()
        XCTAssertEqual(store.retainedFailedDraftCount(for: ptrA.activeVaultID), 2)
        await store.completeUnlock(pointer: ptrB, database: dbB, rawKey: keyB, targetGeneration: 2)
        XCTAssertTrue(store.journalDrafts.isEmpty)
        XCTAssertTrue(store.libraryDrafts.isEmpty)
        let mayQuit = await store.flushDraftsForTermination()
        XCTAssertFalse(mayQuit, "Vault A's drafts still need protection while B is unlocked")
        await store.lock()

        // Re-unlock Vault A -> both drafts restored intact!
        let (rePtrA, reDBA, reKeyA) = try mgrA.unlockExistingVault()
        await store.completeUnlock(pointer: rePtrA, database: reDBA, rawKey: reKeyA, targetGeneration: 3)
        XCTAssertEqual(store.journalDraft(for: entry).body, "Edited decision")
        XCTAssertEqual(store.libraryDraft(for: libNote).title, "Updated GSA")

        // Save both cleanly -> status becomes .saved and drafts clear
        await store.saveJournalDraft(for: entry)
        await store.saveLibraryDraft(for: libNote)
        XCTAssertEqual(store.journalSaveStatus(for: entry.id), .saved)
        XCTAssertEqual(store.librarySaveStatus(for: libNote.id), .saved)
        XCTAssertTrue(store.journalDrafts.isEmpty)
        XCTAssertTrue(store.libraryDrafts.isEmpty)
        await store.lock()
    }

    // REVIEW_2 #3: Backup export MUST fail and leave previous backup & timestamp untouched when unsaved drafts remain.
    func testBackupExportBlockedWhenUnsavedEditsRemain() async throws {
        let dir = try makeTempDir("r2-export-guard")
        let backupURL = dir.appendingPathComponent("Arah-guard.arahbackup")
        defer { try? FileManager.default.removeItem(at: dir) }

        let day = LocalDay(year: 2027, month: 1, day: 10)
        let now = cal.date(for: day, minutesOfDay: 10 * 60)
        let mgr = VaultManager(rootDirectory: dir, keyStore: InMemoryKeyStore(), calendar: cal, clock: FixedClock(now: now))
        let (ptr, db, key) = try mgr.createNewVault()
        let store = AppStore(vaultManager: mgr, calendar: cal, clock: FixedClock(now: now))
        await store.completeUnlock(pointer: ptr, database: db, rawKey: key, targetGeneration: 1)

        let libNote = try await db.saveLibraryNote(LibraryNote(
            id: UUID(), title: "Contract", category: "Contract",
            body: "v1", isPinned: false, goalIDs: [], createdAt: now, updatedAt: now
        ))
        await store.reloadAllData()

        // Create an unsaved Library edit
        store.updateLibraryDraft(note: libNote, title: "Contract", category: "Contract", body: "v2 unsaved", isPinned: false, goalIDs: [])

        let pass = try BackupService.validateNewPassphrase("kopi arah 'backup' guard!", confirmation: "kopi arah 'backup' guard!")
        defer { pass.clear() }

        do {
            try await store.exportBackup(to: backupURL, passphrase: pass)
            XCTFail("Expected exportBackup to throw BackupError.pendingUnsavedChanges")
        } catch let error as BackupError {
            if case .pendingUnsavedChanges = error {
                // Expected!
            } else {
                XCTFail("Unexpected BackupError: \(error)")
            }
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: backupURL.path))
        XCTAssertNil(store.preferences.lastSuccessfulExportAt)

        // Now save the draft -> export succeeds and updates timestamp!
        await store.saveLibraryDraft(for: libNote)
        try await store.exportBackup(to: backupURL, passphrase: pass)
        XCTAssertTrue(FileManager.default.fileExists(atPath: backupURL.path))
        XCTAssertNotNil(store.preferences.lastSuccessfulExportAt)
        await store.lock()
    }

    func testSharedJournalReflectionDrafts() async throws {
        let dir = try makeTempDir("shared-reflections")
        defer { try? FileManager.default.removeItem(at: dir) }
        let manager = VaultManager(rootDirectory: dir, keyStore: InMemoryKeyStore())
        let (ptr, db, key) = try manager.createNewVault()
        let store = AppStore(vaultManager: manager)
        let day = store.todayDay
        for type in [EntryType.morningPriority, .weeklyReflection] {
            _ = try await db.upsertUniqueEntry(localDay: day, type: type, body: "Original", goalIDs: [])
        }
        await store.completeUnlock(pointer: ptr, database: db, rawKey: key, targetGeneration: 1)
        XCTAssertEqual(store.entries.count, 2)
        for entry in store.entries {
            store.updateJournalDraft(entry: entry, body: "Journal edit", goalIDs: [])
            XCTAssertEqual(store.draft(for: day, type: entry.type).body, "Journal edit")
            store.updateDraft(day: day, type: entry.type, body: "Latest", goalIDs: [])
            XCTAssertEqual(store.journalDraft(for: entry).body, "Latest")
            await store.saveJournalDraft(for: entry)
            XCTAssertEqual(store.journalSaveStatus(for: entry.id), .saved)
        }
        let snapshot = try await db.loadSnapshot(generatingRecurrencesThrough: day)
        XCTAssertEqual(snapshot.entries.map(\.body), ["Latest", "Latest"])
        XCTAssertTrue(store.journalDrafts.isEmpty)
        await store.lock()
    }

    func testRestoreVersionTwoBackup() async throws {
        let dir = try makeTempDir("v2-backup")
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("legacy.arahbackup")
        let pass = SensitiveBytes(Array("legacy backup test".utf8))
        defer { pass.clear() }
        let source = try SQLCipherConnection.open(url: url, key: .passphrase(pass))
        try VaultSchema.applyV1(source, createdAt: Date())
        try VaultSchema.migrateV1ToV2(source)
        let db = VaultDatabase(connection: source)
        let now = Date()
        let note = try await db.saveLibraryNote(LibraryNote(
            id: UUID(), title: "Legacy", category: "Pricing", body: "Rates",
            isPinned: true, goalIDs: [], createdAt: now, updatedAt: now
        ))
        await db.close()
        XCTAssertEqual(try BackupService.inspectBackup(url: url, passphrase: pass).schemaVersion, 2)
        let manager = VaultManager(rootDirectory: dir, keyStore: InMemoryKeyStore())
        _ = try manager.restoreIntoNewVault(backupURL: url, passphrase: pass, existingPointer: nil)
        let (_, restored, key) = try manager.unlockExistingVault()
        defer { key.clear() }
        let snap = try await restored.loadSnapshot(generatingRecurrencesThrough: cal.localDay(from: now))
        XCTAssertEqual(snap.metadata.schemaVersion, 3)
        XCTAssertEqual(snap.libraryNotes.first?.id, note.id)
        XCTAssertTrue(snap.entryReferences.isEmpty)
        await restored.close()
    }

    func testReferencePinAndDraftDuringSave() async throws {
        let dir = try makeTempDir("pin")
        defer { try? FileManager.default.removeItem(at: dir) }
        let manager = VaultManager(rootDirectory: dir, keyStore: InMemoryKeyStore())
        let (ptr, db, key) = try manager.createNewVault()
        let store = AppStore(vaultManager: manager)
        let now = Date()
        for title in ["A", "B"] {
            _ = try await db.saveLibraryNote(LibraryNote(
                id: UUID(), title: title, category: "Pricing", body: "Original", isPinned: false,
                goalIDs: [], createdAt: now, updatedAt: now
            ))
        }
        await store.completeUnlock(pointer: ptr, database: db, rawKey: key, targetGeneration: 1)
        let note = try XCTUnwrap(store.libraryNotes.last)
        store.savingLibraryIDs.insert(note.id)
        store.updateLibraryDraft(note: note, title: note.title, category: note.category,
                                 body: note.body, isPinned: false, goalIDs: [])
        XCTAssertNotNil(store.libraryDrafts[note.id])
        store.savingLibraryIDs.remove(note.id)
        store.updateLibraryDraft(note: note, title: note.title, category: note.category,
                                 body: note.body, isPinned: true, goalIDs: [])
        await store.saveLibraryDraft(for: note)
        XCTAssertEqual(store.libraryNotes.first?.id, note.id)
        XCTAssertTrue(store.libraryNotes.first?.isPinned == true)
        await store.lock()
    }

    func testGoalLinkPreservesReferenceDraftAndSurfacesErrors() async throws {
        let dir = try makeTempDir("reference-goals")
        defer { try? FileManager.default.removeItem(at: dir) }
        let manager = VaultManager(rootDirectory: dir, keyStore: InMemoryKeyStore())
        let (ptr, db, key) = try manager.createNewVault()
        let now = Date()
        let goal = try await db.saveGoal(Goal(
            id: UUID(), parentID: nil, level: .year,
            periodStart: LocalDay(year: 2027, month: 1, day: 1), periodEnd: LocalDay(year: 2027, month: 12, day: 31),
            title: "Annual target", purpose: "", successCriterion: "", state: .active, progressMode: .automatic,
            manualPercent: 0, manualCurrent: 0, manualTarget: 1, sortOrder: 0, isArchived: false, createdAt: now, updatedAt: now
        ))
        let note = try await db.saveLibraryNote(LibraryNote(
            id: UUID(), title: "Rates", category: "Pricing", body: "Original", isPinned: false,
            goalIDs: [], createdAt: now, updatedAt: now
        ))
        let store = AppStore(vaultManager: manager)
        await store.completeUnlock(pointer: ptr, database: db, rawKey: key, targetGeneration: 1)
        store.updateLibraryDraft(note: note, title: note.title, category: note.category,
                                 body: "Edited", isPinned: false, goalIDs: [])
        await store.setReferenceGoal(noteID: note.id, goalID: goal.id, linked: true)
        XCTAssertEqual(store.libraryDraft(for: note).goalIDs, [goal.id])
        let before = try await db.loadSnapshot(generatingRecurrencesThrough: store.todayDay)
        XCTAssertEqual(before.libraryNotes.first?.body, "Original")
        await store.saveLibraryDraft(for: note)
        let after = try await db.loadSnapshot(generatingRecurrencesThrough: store.todayDay)
        XCTAssertEqual(after.libraryNotes.first?.body, "Edited")
        XCTAssertEqual(after.libraryNotes.first?.goalIDs, [goal.id])
        await store.setReferenceGoal(noteID: note.id, goalID: goal.id, linked: false)
        XCTAssertEqual(store.libraryNotes.first?.goalIDs, [])
        await db.close()
        await store.setReferenceGoal(noteID: note.id, goalID: goal.id, linked: true)
        XCTAssertNotNil(store.errorMessage)
        await store.lock()
    }
}
