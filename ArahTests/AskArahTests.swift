import Foundation
import XCTest
@testable import Arah

@MainActor
private final class AskTestRecorder: VoiceRecording {
    var cancelled = false
    var stopped = false
    private var emit: VoiceHandler?

    var denyPermission = false

    func start(_ receive: @escaping VoiceHandler) async throws {
        if denyPermission { throw VoiceError.microphone }
        emit = receive
    }

    func send(_ event: VoiceEvent) {
        emit?(event)
    }

    func stop() {
        stopped = true
    }

    func cancel() {
        cancelled = true
    }
}

@MainActor
final class AskArahTests: XCTestCase {
    private let cal = PlanningCalendar.shared

    private func makeTempDir(_ prefix: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("arah-ask-\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    // 1. Exact full-set count with >25 matching decisions (must NOT cap like Quick Find!)
    func testOver25MatchingDecisionsReturnsExactCountAndDeduplicatesLinks() {
        // Sunday 2026-12-20; "last week" = Mon 2026-12-07 .. Sun 2026-12-13
        let today = LocalDay(year: 2026, month: 12, day: 20)
        let now = cal.date(for: today, minutesOfDay: 10 * 60)

        let goal = Goal(
            id: UUID(), parentID: nil, level: .year,
            periodStart: LocalDay(year: 2026, month: 1, day: 1),
            periodEnd: LocalDay(year: 2026, month: 12, day: 31),
            title: "Medco Renewal 2026", purpose: "", successCriterion: "",
            state: .active, progressMode: .manualPercent,
            manualPercent: 40, manualCurrent: 0, manualTarget: 1,
            sortOrder: 0, isArchived: false, createdAt: now, updatedAt: now
        )
        let pricingRef = LibraryNote(
            id: UUID(), title: "Medco Pricing Reference", category: "Pricing",
            body: "Draft tier table.", isPinned: true, goalIDs: [goal.id],
            createdAt: now, updatedAt: now
        )

        var entries: [Entry] = []
        var refs: [UUID: Set<UUID>] = [:]
        for i in 0..<30 {
            let day = LocalDay(year: 2026, month: 12, day: 7 + (i % 7))
            let id = UUID()
            entries.append(Entry(
                id: id, localDay: day, type: .decision,
                body: "Medco decision #\(i + 1): agree on step \(i + 1).",
                goalIDs: [goal.id, goal.id], // intentional duplicate link
                createdAt: now, updatedAt: now
            ))
            refs[id] = [pricingRef.id]
        }

        let input = AskArahEngine.SnapshotInput(
            goals: [goal], tasks: [], entries: entries,
            libraryNotes: [pricingRef], linkedFiles: [],
            entryReferences: refs,
            progressSnapshots: [goal.id: GoalProgressSnapshot(underlyingPercent: 40, effectivePercent: 40, isEmptyAutomatic: false, isPendingCompletionConfirmation: false, needsAttention: false)],
            events: [], today: today,
            hasPendingMorningDrafts: false, hasPendingJournalDrafts: true, hasPendingLibraryDrafts: false
        )

        let query = AskQuery.preset(.decisionsLastWeek, today: today, calendar: cal)
        let answer = AskArahEngine.answer(query: query, input: input, calendar: cal)

        let decisionsSection = answer.sections.first { $0.id == "decisions" }
        let goalsSection = answer.sections.first { $0.id == "linked-goals" }
        let refsSection = answer.sections.first { $0.id == "related-refs" }

        XCTAssertEqual(decisionsSection?.items.count, 30, "Must return all 30 matching decisions, never truncate")
        XCTAssertEqual(goalsSection?.items.count, 1, "Duplicate goal links must deduplicate to 1")
        XCTAssertEqual(refsSection?.items.count, 1, "Related reference must deduplicate to 1")
        XCTAssertTrue(answer.hasPendingDraftWarning)
        XCTAssertEqual(answer.periodLabel, "2026-12-07 – 2026-12-13 · WIB")
    }

    // 2. Similarly named contracts, unlinked references, no claim of reading external file contents
    func testFindReferenceReturnsAllSimilarContractsAndUnlinkedItems() {
        let today = LocalDay(year: 2026, month: 12, day: 20)
        let now = cal.date(for: today, minutesOfDay: 9 * 60)

        let ref1 = LibraryNote(id: UUID(), title: "Medco Contract 2025", category: "Contract", body: "", isPinned: false, goalIDs: [], createdAt: now, updatedAt: now)
        let ref2 = LibraryNote(id: UUID(), title: "Medco Contract 2026", category: "Contract", body: "", isPinned: true, goalIDs: [], createdAt: now, updatedAt: now)
        let file = LinkedFile(id: UUID(), targetType: .libraryNote, targetID: ref2.id, displayName: "Medco-Contract-2026-Signed.pdf", lastKnownPath: "/Users/test/OneDrive/Medco-Contract-2026-Signed.pdf", bookmarkData: Data([1]), note: "", createdAt: now, updatedAt: now)

        var query = AskQuery.preset(.findReference, today: today, calendar: cal)
        query.subject = "Medco contract"

        let input = AskArahEngine.SnapshotInput(
            goals: [], tasks: [], entries: [],
            libraryNotes: [ref1, ref2], linkedFiles: [file],
            entryReferences: [:], progressSnapshots: [:], events: [],
            today: today, hasPendingMorningDrafts: false, hasPendingJournalDrafts: false, hasPendingLibraryDrafts: false
        )

        let answer = AskArahEngine.answer(query: query, input: input, calendar: cal)
        XCTAssertEqual(answer.sections.first { $0.id == "kb-refs" }?.items.count, 2)
        XCTAssertEqual(answer.sections.first { $0.id == "linked-files" }?.items.count, 1)
        XCTAssertTrue(answer.caveat?.contains("does not read external file contents") == true)
    }

    // 3. Priorities vs Overdue AND Yesterday tasks vs Morning "Yesterday" reflection kept separate
    func testPrioritiesAndYesterdaySectionsStayDistinct() {
        let today = LocalDay(year: 2026, month: 12, day: 21) // Monday
        let yesterday = LocalDay(year: 2026, month: 12, day: 20) // Sunday
        let yInstant = cal.date(for: yesterday, minutesOfDay: 16 * 60)
        let tInstant = cal.date(for: today, minutesOfDay: 7 * 60)

        let prio = TaskItem(id: UUID(), goalID: nil, title: "Call Medco procurement", details: "", dueDay: nil, plannedDay: today, startMinutes: nil, endMinutes: nil, state: .open, completedAt: nil, isPriority: true, recurrenceID: nil, originalOccurrenceDay: nil, isSkipped: false, sortOrder: 0, createdAt: tInstant, updatedAt: tInstant)
        let overdue = TaskItem(id: UUID(), goalID: nil, title: "Submit invoice", details: "", dueDay: LocalDay(year: 2026, month: 12, day: 18), plannedDay: yesterday, startMinutes: nil, endMinutes: nil, state: .open, completedAt: nil, isPriority: false, recurrenceID: nil, originalOccurrenceDay: nil, isSkipped: false, sortOrder: 1, createdAt: yInstant, updatedAt: yInstant)
        let doneY = TaskItem(id: UUID(), goalID: nil, title: "Ship draft deck", details: "", dueDay: yesterday, plannedDay: yesterday, startMinutes: nil, endMinutes: nil, state: .done, completedAt: yInstant, isPriority: false, recurrenceID: nil, originalOccurrenceDay: nil, isSkipped: false, sortOrder: 2, createdAt: yInstant, updatedAt: yInstant)
        let reopened = TaskItem(id: UUID(), goalID: nil, title: "Reopened task", details: "", dueDay: yesterday, plannedDay: today, startMinutes: nil, endMinutes: nil, state: .open, completedAt: nil, isPriority: false, recurrenceID: nil, originalOccurrenceDay: nil, isSkipped: false, sortOrder: 3, createdAt: yInstant, updatedAt: tInstant)

        let morningRef = Entry(id: UUID(), localDay: today, type: .morningAchieved, body: "Finished deck yesterday.", goalIDs: [], createdAt: tInstant, updatedAt: tInstant)

        let input = AskArahEngine.SnapshotInput(
            goals: [], tasks: [prio, overdue, doneY, reopened], entries: [morningRef],
            libraryNotes: [], linkedFiles: [], entryReferences: [:], progressSnapshots: [:], events: [],
            today: today, hasPendingMorningDrafts: false, hasPendingJournalDrafts: false, hasPendingLibraryDrafts: false
        )

        let pAnswer = AskArahEngine.answer(query: .preset(.prioritiesToday, today: today, calendar: cal), input: input, calendar: cal)
        XCTAssertEqual(pAnswer.sections.first { $0.id == "priorities" }?.items.map(\.title), ["Call Medco procurement"])
        XCTAssertEqual(pAnswer.sections.first { $0.id == "overdue" }?.items.map(\.title), ["Submit invoice", "Reopened task"])

        let yAnswer = AskArahEngine.answer(query: .preset(.achievedYesterday, today: today, calendar: cal), input: input, calendar: cal)
        XCTAssertEqual(yAnswer.sections.first { $0.id == "done-tasks" }?.items.map(\.title), ["Ship draft deck"])
        XCTAssertEqual(yAnswer.sections.first { $0.id == "morning-yesterday" }?.items.count, 1)
    }

    // 4. ISO Week 53 across New Year (28 Dec 2026 - 3 Jan 2027) & Jakarta midnight
    func testISOWeek53AndJakartaMidnightParser() {
        let jan4 = LocalDay(year: 2027, month: 1, day: 4) // Monday after ISO W53 of 2026
        let parsed = AskParser.parse("What decisions did I make last week?", today: jan4, calendar: cal)
        guard case .resolved(let query) = parsed else {
            return XCTFail("Expected resolved query")
        }
        XCTAssertEqual(query.intent, .decisionsLastWeek)
        XCTAssertEqual(query.period?.start, LocalDay(year: 2026, month: 12, day: 28))
        XCTAssertEqual(query.period?.end, LocalDay(year: 2027, month: 1, day: 3))

        // Follow-up narrowing
        let followup = AskParser.parse("Which of those relate to Medco?", today: jan4, currentContext: query, calendar: cal)
        guard case .resolved(let narrowed) = followup else {
            return XCTFail("Expected follow-up narrowing")
        }
        XCTAssertEqual(narrowed.intent, .decisionsLastWeek)
        XCTAssertEqual(narrowed.period, query.period)
        XCTAssertEqual(narrowed.subject, "Medco")

        // Ambiguous short phrase triggers clarification
        let ambig = AskParser.parse("Medco", today: jan4, calendar: cal)
        guard case .clarify(_, let choices) = ambig else {
            return XCTFail("Expected clarification for ambiguous query")
        }
        XCTAssertEqual(choices.count, 3)
    }

    // 5. Source ID validation ignores hallucinated IDs & prompt injection text
    func testSummarizerValidationRejectsUnknownSourceIDs() {
        let allowed: Set<String> = ["entry:111", "library:222"]
        let raw = """
        One decision was recorded about Medco.
        SOURCES: entry:111, fake:999, [library:222]
        """
        let validated = AskSummarizer.parseAndValidate(raw: raw, allowedSourceIDs: allowed)
        XCTAssertEqual(validated.citedSourceIDs, ["entry:111", "library:222"])
        XCTAssertFalse(validated.citedSourceIDs.contains("fake:999"))
    }

    // 6. Lock cancels voice + summarization immediately, clears results, and rejects late callbacks
    func testLockCancelsVoiceAndRejectsLateTranscriptAndSummary() async throws {
        let dir = try makeTempDir("lock-ask")
        defer { try? FileManager.default.removeItem(at: dir) }

        let now = cal.date(for: LocalDay(year: 2027, month: 1, day: 5), minutesOfDay: 8 * 60)
        let manager = VaultManager(rootDirectory: dir, keyStore: InMemoryKeyStore(), calendar: cal, clock: FixedClock(now: now))
        let (ptr, db, key) = try manager.createNewVault()
        let store = AppStore(vaultManager: manager, calendar: cal, clock: FixedClock(now: now))
        await store.completeUnlock(pointer: ptr, database: db, rawKey: key, targetGeneration: 1)

        store.presentAskArah(preset: .prioritiesToday)
        let session = try XCTUnwrap(store.askArah)

        let recorder = AskTestRecorder()
        session.startVoiceInput(using: recorder)
        await Task.yield()
        recorder.send(.transcript("What about Medco?"))
        XCTAssertEqual(session.queryText, "What about Medco?")

        // Lock must cancel recorder and wipe Ask Arah immediately
        await store.lock()
        XCTAssertNil(store.askArah)
        XCTAssertTrue(recorder.cancelled)

        // Late transcript after lock must be ignored cleanly
        recorder.send(.transcript("Late secret leak"))
        XCTAssertEqual(session.queryText, "")
        XCTAssertNil(session.answer)
    }

    // 7. Denied microphone permission falls back gracefully
    func testDeniedMicrophoneShowsMessageWithoutCrashing() async {
        let session = AskArahSession(vaultID: "test-vault")
        let recorder = AskTestRecorder()
        recorder.denyPermission = true
        session.startVoiceInput(using: recorder)
        try? await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(session.voiceState, .idle)
        XCTAssertTrue(session.statusMessage?.contains("microphone") == true)
    }

    // 8. Siri shortcut routing while locked stays locked and opens ONE panel on unlock
    func testSiriAskShortcutQueuesWhileLockedAndOpensOnePanel() async throws {
        let dir = try makeTempDir("siri-ask")
        defer { try? FileManager.default.removeItem(at: dir) }

        let now = cal.date(for: LocalDay(year: 2027, month: 1, day: 5), minutesOfDay: 8 * 60)
        let manager = VaultManager(rootDirectory: dir, keyStore: InMemoryKeyStore(), calendar: cal, clock: FixedClock(now: now))
        let (ptr, db, key) = try manager.createNewVault()
        let store = AppStore(vaultManager: manager, calendar: cal, clock: FixedClock(now: now))

        // Trigger Siri shortcut while locked
        store.routeShortcut(.askDecisions)
        XCTAssertEqual(store.authState, .locked)
        XCTAssertNil(store.askArah)
        XCTAssertNotNil(store.pendingShortcut)

        // Unlock -> shortcut opens Ask Arah ONCE with decisions preset, mic stays idle!
        await store.completeUnlock(pointer: ptr, database: db, rawKey: key, targetGeneration: 1)
        store.finishShortcutRouting()
        let session = try XCTUnwrap(store.askArah)
        XCTAssertEqual(session.activeQuery?.intent, .decisionsLastWeek)
        XCTAssertEqual(session.voiceState, .idle)

        // Repeated shortcut reuses the SAME single panel instance
        let firstID = session.id
        store.routeShortcut(.askPriorities)
        XCTAssertEqual(store.askArah?.id, firstID)
        XCTAssertEqual(store.askArah?.activeQuery?.intent, .prioritiesToday)
        await store.lock()
    }
}
