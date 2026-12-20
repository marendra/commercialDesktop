import Foundation
import Observation

struct VoiceAnswer {
    var text = ""
    var include = true
    var original: String?
    var suggestion: String?
    var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
}

@MainActor @Observable
final class VoiceReflection: Identifiable {
    static let fields: [EntryType] = [.morningAchieved, .morningPriority, .morningBlocker]
    static let prompts = ["What did I achieve yesterday?", "What matters most today?", "What is blocking me, or what did I learn?"]
    enum State { case idle, starting, listening, finishing, improving }

    let id = UUID()
    let day: LocalDay
    let vaultID: String
    var lastReviewedDay: LocalDay
    var baseline: [EntryDraft]
    var answers = Array(repeating: VoiceAnswer(), count: 3)
    var index = 0
    var reviewing = false
    var message: String?
    var started = Date()
    private(set) var state: State = .idle
    private(set) var live = ""
    private var generation = 0
    private var recorder: (any VoiceRecording)?
    private var work: Task<Void, Never>?
    private var deadline: Task<Void, Never>?
    private var advanceAfterStop = false
    private var closed = false

    init(day: LocalDay, vaultID: String, openedOn: LocalDay, baseline: [EntryDraft]) {
        self.day = day
        self.vaultID = vaultID
        self.lastReviewedDay = openedOn
        self.baseline = baseline
    }

    var included: [Int] { answers.indices.filter { answers[$0].include && !answers[$0].trimmed.isEmpty } }

    func record(using service: any VoiceRecording = VoiceSpeech()) {
        guard !closed, state == .idle else { return }
        generation += 1
        let token = generation
        state = .starting
        message = nil
        live = ""
        advanceAfterStop = false
        recorder = service
        work = Task { [weak self] in
            do {
                try await service.start { [weak self] event in
                    guard let self, token == generation else { return }
                    switch event {
                    case .transcript(let text): live = text
                    case .finished: complete()
                    case .failure(let error): complete(error: error)
                    }
                }
                guard let self, token == generation else { service.cancel(); return }
                started = Date()
                state = .listening
            } catch {
                guard let self, token == generation else { return }
                complete(error: (error as? VoiceError)?.localizedDescription ?? VoiceError.input.localizedDescription)
            }
        }
    }

    func stop(advance: Bool = false) {
        guard state == .listening else { return }
        advanceAfterStop = advance
        state = .finishing
        let token = generation
        deadline = Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            guard !Task.isCancelled, let self, token == generation else { return }
            complete(error: "Finishing took too long. Review any partial text.")
        }
        recorder?.stop()
    }

    private func complete(error: String? = nil) {
        let captured = live.trimmingCharacters(in: .whitespacesAndNewlines)
        let advance = advanceAfterStop
        cancelOperation()
        guard !captured.isEmpty else {
            message = error ?? "No speech detected. Your previous answer is unchanged."
            return
        }
        let previous = answers[index]
        answers[index] = VoiceAnswer(text: captured, original: previous.trimmed.isEmpty ? nil : previous.text)
        message = error
        if advance && error == nil { next() }
    }

    func next() {
        guard state == .idle else { return }
        message = nil
        if index == answers.count - 1 { reviewing = true }
        else { index += 1 }
    }

    func improve(using transform: @escaping @Sendable (String) async throws -> String = EnglishCoach.improve) {
        guard !closed, state == .idle, !answers[index].trimmed.isEmpty else { return }
        generation += 1
        let token = generation
        let source = answers[index].text
        let field = index
        message = nil
        state = .improving
        work = Task { [weak self] in
            let result = try? await transform(source)
            guard let self, token == generation else { return }
            state = .idle
            guard field == index, answers[field].text == source else { return }
            guard let result, !result.isEmpty else {
                message = result == nil && !EnglishCoach.available ? VoiceError.writing.localizedDescription :
                    "No suggestion available. Try a shorter answer. Your text is unchanged."
                return
            }
            if source == result { message = "No changes suggested." }
            else { answers[field].suggestion = result }
        }
    }

    func acceptSuggestion() {
        guard let suggestion = answers[index].suggestion else { return }
        if answers[index].original == nil { answers[index].original = answers[index].text }
        answers[index].text = suggestion
        answers[index].suggestion = nil
    }

    func cancelOperation() {
        generation += 1
        work?.cancel()
        deadline?.cancel()
        recorder?.cancel()
        work = nil
        deadline = nil
        recorder = nil
        live = ""
        state = .idle
    }

    func clear() {
        closed = true
        cancelOperation()
        baseline = Array(repeating: EntryDraft(body: "", goalIDs: [], revision: 0), count: 3)
        answers = Array(repeating: VoiceAnswer(), count: 3)
        message = nil
    }
}

extension AppStore {
    func presentVoice(day: LocalDay? = nil) {
        guard authState == .unlocked, !loadingSession, let vaultID = activePointer?.activeVaultID, voice == nil else { return }
        dismissVoiceCapture()
        dismissAskArah()
        refreshTodayIfCrossedMidnight()
        selectedDay = day ?? todayDay
        selectedSection = .today
        voice = VoiceReflection(day: selectedDay, vaultID: vaultID, openedOn: todayDay,
                                baseline: VoiceReflection.fields.map { draft(for: selectedDay, type: $0) })
    }

    func dismissVoice() {
        voice?.clear()
        voice = nil
    }

    func applyVoice(_ capture: VoiceReflection, taskTitle: String? = nil) {
        guard voice === capture, authState == .unlocked, activePointer?.activeVaultID == capture.vaultID,
              capture.state == .idle, capture.reviewing, !capture.included.isEmpty else { return }
        refreshTodayIfCrossedMidnight()
        let current = VoiceReflection.fields.map { draft(for: capture.day, type: $0) }
        if current != capture.baseline || capture.lastReviewedDay != todayDay {
            capture.baseline = current
            capture.lastReviewedDay = todayDay
            capture.message = "The date or existing text changed. Review the date and additions again before applying."
            return
        }
        for index in capture.included {
            let old = current[index]
            let text = (old.body.isEmpty ? "" : old.body + "\n") + capture.answers[index].trimmed
            updateDraft(day: capture.day, type: VoiceReflection.fields[index], body: text, goalIDs: old.goalIDs)
        }
        if let taskTitle { pendingVoiceTask = (taskTitle, capture.day) }
        selectedDay = capture.day
        selectedSection = .today
        dismissVoice()
    }
}
