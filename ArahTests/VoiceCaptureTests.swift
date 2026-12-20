import Foundation
import XCTest
@testable import Arah

private struct MockVoiceCaptureInterpreter: VoiceCaptureInterpreting {
    let result: Result<VoiceCaptureProposal, Error>
    let delayNanoseconds: UInt64

    init(_ proposal: VoiceCaptureProposal, delayNanoseconds: UInt64 = 0) {
        self.result = .success(proposal)
        self.delayNanoseconds = delayNanoseconds
    }

    init(error: Error) {
        self.result = .failure(error)
        self.delayNanoseconds = 0
    }

    func interpret(_ transcript: String) async throws -> VoiceCaptureProposal {
        if delayNanoseconds > 0 {
            try await Task.sleep(nanoseconds: delayNanoseconds)
        }
        return try result.get()
    }
}

@MainActor
private final class FakeVoiceRecorder: VoiceRecording {
    var cancelled = false
    var stopped = false
    private var handler: VoiceHandler?

    func start(_ receive: @escaping VoiceHandler) async throws {
        handler = receive
    }

    func emit(_ event: VoiceEvent) {
        handler?(event)
    }

    func stop() {
        stopped = true
        handler?(.finished)
    }

    func cancel() {
        cancelled = true
        handler = nil
    }
}

final class VoiceCaptureTests: XCTestCase {
    private let calendar = PlanningCalendar.shared
    private let today = LocalDay(year: 2026, month: 12, day: 15) // Tuesday

    private func makeGoal(title: String, archived: Bool = false) -> Goal {
        Goal(
            id: UUID(),
            parentID: nil,
            level: .year,
            periodStart: LocalDay(year: 2026, month: 1, day: 1),
            periodEnd: LocalDay(year: 2026, month: 12, day: 31),
            title: title,
            purpose: "",
            successCriterion: "",
            state: .active,
            progressMode: .manualPercent,
            manualPercent: 0,
            manualCurrent: 0,
            manualTarget: 1,
            sortOrder: 0,
            isArchived: archived,
            createdAt: Date(timeIntervalSince1970: 0),
            updatedAt: Date(timeIntervalSince1970: 0)
        )
    }

    func testDeterministicParsesJournalDecisionWithGoalMatch() {
        let medco = makeGoal(title: "Close Medco pilot")
        let draft = VoiceCaptureParser.parse(
            "Log a decision about Medco: we will send the revised pilot pricing Friday.",
            today: today,
            goals: [medco],
            calendar: calendar
        )
        XCTAssertEqual(draft.destination, .journal(.decision))
        XCTAssertEqual(draft.goalHint, "Medco")
        XCTAssertEqual(draft.resolvedGoalIDs, [medco.id])
        XCTAssertEqual(draft.source, .deterministic)
        XCTAssertFalse(draft.isLowConfidence)
        XCTAssertTrue(draft.warnings.isEmpty)
    }

    func testDeterministicParsesTaskRelativeDayAndTimeInJakarta() {
        let draft = VoiceCaptureParser.parse(
            "Add a task to call Budi tomorrow at 9:30 am",
            today: today,
            goals: [],
            calendar: calendar
        )
        XCTAssertEqual(draft.destination, .task)
        XCTAssertEqual(draft.plannedDay, LocalDay(year: 2026, month: 12, day: 16))
        XCTAssertEqual(draft.startMinutes, 9 * 60 + 30)
        XCTAssertEqual(draft.endMinutes, 10 * 60)
        XCTAssertTrue(draft.title.lowercased().contains("call budi"))
        XCTAssertFalse(draft.isLowConfidence)
    }

    func testDeterministicParsesLibraryNoteAndCategory() {
        let abc = makeGoal(title: "Expand ABC account")
        let draft = VoiceCaptureParser.parse(
            "Save a library reference for ABC: MSA pricing terms require annual CPI cap.",
            today: today,
            goals: [abc],
            calendar: calendar
        )
        XCTAssertEqual(draft.destination, .libraryNote)
        XCTAssertEqual(draft.category, "Contract")
        XCTAssertEqual(draft.resolvedGoalIDs, [abc.id])
        XCTAssertEqual(draft.title, "ABC")
        XCTAssertTrue(draft.body.contains("MSA pricing terms"))
    }

    func testDeterministicRoutesQuestionsToAskArah() {
        let draft = VoiceCaptureParser.parse(
            "What did we decide about Medco last week?",
            today: today,
            goals: [],
            calendar: calendar
        )
        XCTAssertEqual(draft.destination, .askArah)
        XCTAssertFalse(draft.isLowConfidence)
    }

    func testUnsupportedDatePhraseProducesWarningInsteadOfSilentSubstitution() {
        let draft = VoiceCaptureParser.parse(
            "Add a task to review contract in 3 weeks",
            today: today,
            goals: [],
            calendar: calendar
        )
        XCTAssertEqual(draft.destination, .task)
        XCTAssertNil(draft.plannedDay)
        XCTAssertFalse(draft.warnings.isEmpty)
        XCTAssertTrue(draft.warnings.joined(separator: " ").contains("in 3 weeks"))
    }

    func testValidatorRejectsHallucinatedGoalAndInvalidDestination() {
        let medco = makeGoal(title: "Medco pilot")
        let abc = makeGoal(title: "ABC renewal")

        let invalidDest = VoiceCaptureProposal(destination: "delete_all")
        XCTAssertNil(VoiceCaptureValidator.validate(
            proposal: invalidDest,
            rawTranscript: "Delete everything",
            today: today,
            goals: [medco, abc],
            calendar: calendar
        ))

        let hallucinatedGoal = VoiceCaptureProposal(
            destination: "journal",
            journalType: "decision",
            title: nil,
            body: "Agreed on pricing",
            relativeDay: "yesterday",
            time24h: nil,
            category: nil,
            goalHint: "ABC" // NOT in transcript!
        )
        let validated = VoiceCaptureValidator.validate(
            proposal: hallucinatedGoal,
            rawTranscript: "Agreed on Medco pricing yesterday",
            today: today,
            goals: [medco, abc],
            calendar: calendar
        )
        XCTAssertNotNil(validated)
        XCTAssertEqual(validated?.destination, .journal(.decision))
        XCTAssertEqual(validated?.entryDay, LocalDay(year: 2026, month: 12, day: 14))
        XCTAssertNil(validated?.goalHint)
        XCTAssertEqual(validated?.resolvedGoalIDs, [])
        XCTAssertTrue(validated?.warnings.joined(separator: " ").contains("Ignored unmatched topic hint") == true)
    }

    func testUnknownClientNeverMatchesUnrelatedGoal() {
        let medco = makeGoal(title: "Medco pilot")
        let draft = VoiceCaptureParser.parse(
            "Log a decision about Pertamina: waiting on legal review.",
            today: today,
            goals: [medco],
            calendar: calendar
        )
        XCTAssertEqual(draft.resolvedGoalIDs, [])
        XCTAssertTrue(draft.warnings.joined(separator: " ").contains("Pertamina"))
    }

    @MainActor
    func testSessionClearStopsRecordingAndDiscardsLateModelResponse() async {
        let session = VoiceCaptureSession(vaultID: "v1")
        let recorder = FakeVoiceRecorder()
        session.toggleRecording(using: recorder)
        await Task.yield()
        XCTAssertEqual(session.voiceState, .listening)

        recorder.emit(.transcript("maybe remember to check pricing"))
        XCTAssertEqual(session.transcript, "maybe remember to check pricing")

        let slowInterpreter = MockVoiceCaptureInterpreter(
            VoiceCaptureProposal(destination: "task", title: "Late task"),
            delayNanoseconds: 120_000_000
        )
        session.analyzeTranscript(today: today, goals: [], interpreter: slowInterpreter)
        session.clear()

        XCTAssertTrue(recorder.cancelled)
        XCTAssertEqual(session.transcript, "")
        XCTAssertNil(session.draft)

        try? await Task.sleep(for: .milliseconds(160))
        XCTAssertNil(session.draft, "Late interpreter response must never repopulate cleared session")
    }

    @MainActor
    func testSessionFallsBackGracefullyWhenModelUnavailable() async {
        let session = VoiceCaptureSession(vaultID: "v1")
        session.transcript = "checked in with Budi about the invoice"
        let failing = MockVoiceCaptureInterpreter(error: VoiceError.writing)
        session.analyzeTranscript(today: today, goals: [], interpreter: failing)
        for _ in 0..<20 where session.isInterpreting {
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertNotNil(session.draft)
        XCTAssertEqual(session.draft?.destination, .journal(.observation))
        XCTAssertEqual(session.draft?.source, .deterministic)
    }

    @MainActor
    func testStoreMutualExclusionAndLockTeardown() async throws {
        let now = calendar.date(for: today, minutesOfDay: 8 * 60)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ArahVoiceCapture-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let mgr = VaultManager(rootDirectory: root, keyStore: InMemoryKeyStore(), calendar: calendar, clock: FixedClock(now: now))
        let (ptr, db, key) = try mgr.createNewVault()
        let store = AppStore(vaultManager: mgr, calendar: calendar, clock: FixedClock(now: now))
        await store.completeUnlock(pointer: ptr, database: db, rawKey: key, targetGeneration: 1)
        XCTAssertEqual(store.authState, .unlocked)

        store.presentVoiceCapture()
        XCTAssertNotNil(store.voiceCapture)

        // Opening Ask Arah closes Voice Capture (mutually exclusive)
        store.presentAskArah()
        XCTAssertNil(store.voiceCapture)
        XCTAssertNotNil(store.askArah)

        // Opening Voice Capture closes Ask Arah
        store.presentVoiceCapture()
        XCTAssertNil(store.askArah)
        XCTAssertNotNil(store.voiceCapture)
        store.voiceCapture?.transcript = "Private spoken text"

        // Lock clears immediately
        await store.lock()
        XCTAssertNil(store.voiceCapture)
        XCTAssertEqual(store.authState, .locked)
    }

    @MainActor
    func testCommitVoiceCapturePersistsJournalTaskAndLibraryNoteAndShortcutsRoute() async throws {
        let now = calendar.date(for: today, minutesOfDay: 8 * 60)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ArahVoiceCommit-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let mgr = VaultManager(rootDirectory: root, keyStore: InMemoryKeyStore(), calendar: calendar, clock: FixedClock(now: now))
        let (ptr, db, key) = try mgr.createNewVault()
        let store = AppStore(vaultManager: mgr, calendar: calendar, clock: FixedClock(now: now))
        await store.completeUnlock(pointer: ptr, database: db, rawKey: key, targetGeneration: 1)
        XCTAssertEqual(store.authState, .unlocked)

        // 1. Journal decision
        store.presentVoiceCapture()
        let jSession = try XCTUnwrap(store.voiceCapture)
        jSession.transcript = "Log a decision about Medco: ship pilot Friday."
        jSession.analyzeTranscript(today: store.todayDay, goals: store.goals, calendar: calendar)
        await store.commitVoiceCapture(jSession)
        XCTAssertTrue(store.entries.contains { $0.type == .decision && $0.body.contains("pilot") })

        // 2. Task
        store.presentVoiceCapture()
        let tSession = try XCTUnwrap(store.voiceCapture)
        tSession.transcript = "Add a task to call Budi tomorrow at 9 am"
        tSession.analyzeTranscript(today: store.todayDay, goals: store.goals, calendar: calendar)
        await store.commitVoiceCapture(tSession)
        XCTAssertTrue(store.tasks.contains { $0.title.lowercased().contains("call budi") && $0.startMinutes == 540 })

        // 3. Library reference
        store.presentVoiceCapture()
        let lSession = try XCTUnwrap(store.voiceCapture)
        lSession.transcript = "Save a library reference for ABC: MSA CPI cap applies yearly."
        lSession.analyzeTranscript(today: store.todayDay, goals: store.goals, calendar: calendar)
        await store.commitVoiceCapture(lSession)
        XCTAssertTrue(store.libraryNotes.contains { $0.category == "Contract" && $0.body.contains("CPI cap") })

        // 4. Siri routes
        store.routeShortcut(.libraryNote)
        XCTAssertEqual(store.selectedSection, .library)
        XCTAssertTrue(store.showNewLibraryNoteSheet)
        store.showNewLibraryNoteSheet = false

        store.routeShortcut(.voiceCapture)
        XCTAssertNotNil(store.voiceCapture)
        store.dismissVoiceCapture()
        await store.lock()
    }
}
