import XCTest
@testable import Arah

@MainActor
private final class TestRecorder: VoiceRecording {
    var handler: VoiceHandler?
    var error: VoiceError?
    var cancelled = false
    func start(_ receive: @escaping VoiceHandler) async throws {
        if let error { throw error }
        handler = receive
    }
    func stop() { handler?(.finished) }
    func cancel() { cancelled = true }
}

@MainActor
final class VoiceReflectionTests: XCTestCase {
    private let calendar = PlanningCalendar.shared
    private let day = LocalDay(year: 2027, month: 3, day: 1)

    private func withStore(_ test: (AppStore, VaultDatabase, MutableClock) async throws -> Void) async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let clock = MutableClock(calendar.date(for: day, minutesOfDay: 420))
        let manager = VaultManager(rootDirectory: url, keyStore: InMemoryKeyStore(), clock: clock)
        let (pointer, db, key) = try manager.createNewVault()
        let store = AppStore(vaultManager: manager, clock: clock)
        store.routeShortcut(.reflection)
        XCTAssertNil(store.voice)
        XCTAssertEqual(store.authState, .locked)
        await store.completeUnlock(pointer: pointer, database: db, rawKey: key, targetGeneration: 1)
        do { try await test(store, db, clock) }
        catch { await store.lock(); throw error }
        await store.lock()
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<100 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTFail("Timed out waiting for voice state")
    }

    func testEnglishLocaleAndPartialReplacement() async {
        let uk = Locale(identifier: "en_GB")
        let us = Locale(identifier: "en_US")
        XCTAssertEqual(VoiceSpeech.englishLocale([us, uk], preferred: uk), uk)
        XCTAssertNil(VoiceSpeech.englishLocale([Locale(identifier: "fr_FR")]))
        var segments = TranscriptSegments()
        XCTAssertEqual(segments.replace(from: 0, to: 1, with: "Tomorrow"), "Tomorrow")
        XCTAssertEqual(segments.replace(from: 0, to: 2, with: "Today."), "Today.")
        XCTAssertEqual(segments.replace(from: 2, to: 3, with: " Call"), "Today. Call")
        XCTAssertEqual(segments.replace(from: 2, to: 4, with: " Call Sam."), "Today. Call Sam.")
        XCTAssertEqual(segments.replace(from: 0, to: 4, with: "Today, call Sam."), "Today, call Sam.")
    }

    func testShortcutUnlockSingleSheetAndDestinations() async throws {
        try await withStore { store, _, _ in
            let capture = try XCTUnwrap(store.voice)
            XCTAssertEqual(capture.state, .idle)
            XCTAssertEqual(store.selectedSection, .today)
            store.routeShortcut(.reflection)
            XCTAssertTrue(store.voice === capture)
            store.dismissVoice()
            store.routeShortcut(.journal)
            XCTAssertTrue(store.showNewNoteSheet)
            store.showNewNoteSheet = false
            store.routeShortcut(.task)
            XCTAssertTrue(store.showNewTaskSheet)
            XCTAssertEqual(store.preselectedTaskDate, day)
            store.showNewTaskSheet = false
            store.routeShortcut(.weekly)
            XCTAssertEqual(store.selectedSection, .review)
            XCTAssertEqual(store.selectedWeekStart, calendar.weekRange(containing: day).start)
        }
    }

    func testLockStopsRecordingAndRejectsLateTranscript() async throws {
        try await withStore { store, _, _ in
            let capture = try XCTUnwrap(store.voice)
            let service = TestRecorder()
            capture.record(using: service)
            try await waitUntil { capture.state == .listening }
            service.handler?(.transcript("Confidential"))
            capture.answers[1].text = "Private"
            await store.lock()
            service.handler?(.transcript("Late"))
            XCTAssertTrue(service.cancelled)
            XCTAssertNil(store.voice)
            XCTAssertEqual(capture.live, "")
            XCTAssertTrue(capture.included.isEmpty)
            XCTAssertTrue(store.drafts.isEmpty)
        }
    }

    func testDenialSilenceAndRerecordOneAnswer() async throws {
        try await withStore { store, _, _ in
            let capture = try XCTUnwrap(store.voice)
            capture.answers[0].text = "Old"
            capture.answers[1].text = "Keep this"
            let denied = TestRecorder()
            denied.error = .microphone
            capture.record(using: denied)
            try await waitUntil { capture.state == .idle }
            XCTAssertNotNil(capture.message)
            let silent = TestRecorder()
            capture.record(using: silent)
            try await waitUntil { capture.state == .listening }
            capture.stop()
            XCTAssertEqual(capture.answers[0].text, "Old")
            let service = TestRecorder()
            capture.record(using: service)
            try await waitUntil { capture.state == .listening }
            silent.handler?(.transcript("Stale"))
            XCTAssertTrue(capture.live.isEmpty)
            service.handler?(.transcript("New"))
            capture.stop(advance: true)
            XCTAssertEqual(capture.index, 1)
            XCTAssertEqual(capture.answers[0].text, "New")
            XCTAssertEqual(capture.answers[0].original, "Old")
            XCTAssertEqual(capture.answers[1].text, "Keep this")
            XCTAssertTrue(store.drafts.isEmpty)
        }
    }

    func testInterruptedRecordingAndCancellationDoNotWrite() async throws {
        try await withStore { store, _, _ in
            let capture = try XCTUnwrap(store.voice)
            let service = TestRecorder()
            capture.record(using: service)
            try await waitUntil { capture.state == .listening }
            service.handler?(.transcript("Partial"))
            service.handler?(.failure("Device disconnected"))
            XCTAssertEqual(capture.state, .idle)
            XCTAssertEqual(capture.answers[0].text, "Partial")
            XCTAssertEqual(capture.message, "Device disconnected")
            store.dismissVoice()
            service.handler?(.finished)
            XCTAssertTrue(capture.included.isEmpty)
            XCTAssertTrue(store.drafts.isEmpty)
        }
    }

    func testEnglishSuggestionRequiresExplicitAcceptance() async throws {
        try await withStore { store, _, _ in
            let capture = try XCTUnwrap(store.voice)
            capture.answers[0].text = "I has a plan."
            capture.improve { _ in "I have a plan." }
            try await waitUntil { capture.state == .idle }
            XCTAssertEqual(capture.answers[0].text, "I has a plan.")
            capture.acceptSuggestion()
            XCTAssertEqual(capture.answers[0].text, "I have a plan.")
            XCTAssertEqual(capture.answers[0].original, "I has a plan.")
            XCTAssertTrue(store.drafts.isEmpty)
        }
    }

    func testConflictAppendGoalPreservationAndNoDuplicateSave() async throws {
        try await withStore { store, db, _ in
            let now = store.clock.now
            let goal = try await db.saveGoal(Goal(
                id: UUID(), parentID: nil, level: .year, periodStart: day, periodEnd: day,
                title: "Sales", purpose: "", successCriterion: "", state: .active, progressMode: .automatic,
                manualPercent: 0, manualCurrent: 0, manualTarget: 1, sortOrder: 0, isArchived: false,
                createdAt: now, updatedAt: now))
            let capture = try XCTUnwrap(store.voice)
            capture.answers[0].text = "Approved"
            capture.answers[1].text = "Skipped"
            capture.answers[1].include = false
            capture.reviewing = true
            store.updateDraft(day: day, type: .morningAchieved, body: "Existing", goalIDs: [goal.id])
            store.applyVoice(capture)
            XCTAssertNotNil(capture.message)
            XCTAssertTrue(store.voice === capture)
            store.applyVoice(capture, taskTitle: "Approved")
            XCTAssertEqual(store.pendingVoiceTask?.title, "Approved")
            store.applyVoice(capture)
            await store.flushAllDrafts()
            let snapshot = try await db.loadSnapshot(generatingRecurrencesThrough: day)
            XCTAssertEqual(snapshot.entries.map(\.body), ["Existing\nApproved"])
            XCTAssertEqual(snapshot.entries.first?.goalIDs, [goal.id])
            XCTAssertTrue(snapshot.tasks.isEmpty)
        }
    }

    func testMidnightAndFailedSaveRetainApprovedDraft() async throws {
        try await withStore { store, db, clock in
            let capture = try XCTUnwrap(store.voice)
            capture.answers[2].text = "Blocked"
            capture.reviewing = true
            clock.now = calendar.date(for: calendar.addingDays(1, to: day), minutesOfDay: 1)
            store.applyVoice(capture)
            XCTAssertNotNil(capture.message)
            XCTAssertTrue(store.drafts.isEmpty)
            await db.close()
            store.applyVoice(capture)
            await store.flushAllDrafts()
            XCTAssertTrue(store.hasUnsavedFailedDraft)
            XCTAssertEqual(store.draft(for: day, type: .morningBlocker).body, "Blocked")
        }
    }
}
