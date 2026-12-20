import SwiftUI

struct VoiceReflectionView: View {
    @Environment(AppStore.self) private var store
    @Bindable var capture: VoiceReflection
    @State private var taskLine: String?
    @State private var confirmCancel = false

    private var lines: [String] {
        capture.included.flatMap { capture.answers[$0].trimmed.components(separatedBy: .newlines) }
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label(capture.reviewing ? "Review your reflection" : "Voice Reflection",
                      systemImage: capture.reviewing ? "checklist" : "waveform")
                    .font(.title2.weight(.semibold))
                Spacer()
                Text("\(capture.day.stringValue) · WIB").foregroundStyle(.secondary)
            }
            if capture.day != store.todayDay {
                Label("You’re adding to a different day. Check the date above.", systemImage: "calendar")
                    .foregroundStyle(.orange)
            }
            Divider()
            if capture.reviewing { review } else { editor }
            if let message = capture.message {
                Label(message, systemImage: "info.circle").foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            Text("Audio stays on this Mac. Locking discards this preview. Only approved text is saved.")
                .font(.caption).foregroundStyle(.secondary)
            footer
        }
        .padding(22)
        .frame(width: 610)
        .alert("Discard this reflection?", isPresented: $confirmCancel) {
            Button("Keep Editing", role: .cancel) {}
            Button("Discard", role: .destructive) { store.dismissVoice() }
        }
    }

    private var editor: some View {
        let field = capture.index
        return VStack(alignment: .leading, spacing: 12) {
            Picker("Prompt", selection: $capture.index) {
                Text("1   Yesterday").tag(0)
                Text("2   Today").tag(1)
                Text("3   Blockers & learning").tag(2)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .disabled(capture.state != .idle)
            .onChange(of: capture.index) { capture.message = nil }
            Text(VoiceReflection.prompts[capture.index]).font(.headline)
            if capture.state == .idle || capture.state == .improving {
                TextEditor(text: Binding(get: { capture.answers[field].text }, set: { text in
                    guard field == capture.index, capture.state == .idle else { return }
                    capture.answers[field].text = text
                    capture.answers[field].suggestion = nil
                    capture.message = nil
                }))
                .autocorrectionDisabled()
                .accessibilityLabel(VoiceReflection.prompts[capture.index])
                .font(.body)
                .frame(height: 122)
                .padding(6)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                .disabled(capture.state != .idle)
            } else {
                ScrollView {
                    Text(capture.live.isEmpty ? "Speak in English when recording starts." : capture.live)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .foregroundStyle(capture.live.isEmpty ? .secondary : .primary)
                }
                .frame(height: 122)
            }
            controls
            if capture.state == .idle && !EnglishCoach.available {
                Text("Improve My English requires Apple Intelligence on this Mac. You can still record and edit.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let suggestion = capture.answers[capture.index].suggestion {
                GroupBox {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Suggested wording", systemImage: "sparkles").font(.headline)
                        ScrollView {
                            Text(suggestion).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                        }.frame(maxHeight: 85)
                        Text("Check names, dates and numbers before using this suggestion.").font(.caption)
                        HStack {
                            Button("Keep Mine") { capture.answers[capture.index].suggestion = nil }
                            Button("Use Suggestion") { capture.acceptSuggestion() }.buttonStyle(.borderedProminent)
                        }
                    }
                    .padding(5)
                }
            }
        }
    }

    private var controls: some View {
        HStack {
            switch capture.state {
            case .idle:
                Button {
                    capture.record()
                } label: {
                    Label(capture.answers[capture.index].trimmed.isEmpty ? "Record" : "Re-record", systemImage: "mic.fill")
                }
                .buttonStyle(.borderedProminent)
                .help("A new recording replaces only this answer when speech is detected.")
                Button("Improve My English", systemImage: "sparkles") { capture.improve() }
                    .disabled(capture.answers[capture.index].trimmed.isEmpty || !EnglishCoach.available)
                if let original = capture.answers[capture.index].original {
                    Button("Restore Original") {
                        capture.answers[capture.index] = VoiceAnswer(text: original)
                    }
                }
            case .listening:
                Label("Recording", systemImage: "record.circle.fill").foregroundStyle(.red)
                Text(capture.started, style: .timer).monospacedDigit()
                Spacer()
                Button("Stop") { capture.stop() }.buttonStyle(.borderedProminent)
                Button("Stop & Next") { capture.stop(advance: true) }
            case .starting, .finishing, .improving:
                ProgressView().controlSize(.small)
                Text(capture.state == .starting ? "Preparing microphone…" :
                        capture.state == .improving ? "Checking wording on this Mac…" : "Finishing transcript…")
            }
        }
    }

    private var review: some View {
        VStack(alignment: .leading, spacing: 10) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(capture.answers.indices, id: \.self) { i in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Toggle(VoiceReflection.prompts[i], isOn: $capture.answers[i].include)
                                    .disabled(capture.answers[i].trimmed.isEmpty).font(.headline)
                                Spacer()
                                Button("Edit") {
                                    capture.index = i
                                    capture.reviewing = false
                                    capture.message = nil
                                }
                            }
                            if !capture.baseline[i].body.isEmpty {
                                Text("Already saved or drafted").font(.caption).foregroundStyle(.secondary)
                                Text(capture.baseline[i].body).foregroundStyle(.secondary)
                            }
                            Text(capture.answers[i].trimmed.isEmpty ? "No addition" : capture.answers[i].trimmed)
                                .foregroundStyle(capture.included.contains(i) ? Color.primary : Color.secondary)
                        }
                        Divider()
                    }
                }
            }.frame(height: 280)
            Picker("After applying", selection: $taskLine) {
                Text("No task").tag(String?.none)
                ForEach(lines, id: \.self) { line in
                    Text("Draft task · " + String(line.prefix(55))).tag(Optional(line))
                }
            }
            .onChange(of: lines) { if let taskLine, !lines.contains(taskLine) { self.taskLine = nil } }
            if taskLine != nil { Text("You’ll review the task in the task editor before saving.").font(.caption) }
        }
    }

    private var footer: some View {
        HStack {
            Button("Cancel") {
                capture.cancelOperation()
                if capture.answers.contains(where: { !$0.trimmed.isEmpty }) { confirmCancel = true }
                else { store.dismissVoice() }
            }.keyboardShortcut(.cancelAction)
            Spacer()
            if capture.reviewing {
                Button("Back") { capture.reviewing = false }
                Button(capture.day == store.todayDay ? "Apply to Today" : "Apply to \(capture.day.stringValue)") {
                    let task = taskLine.flatMap { lines.contains($0) ? $0 : nil }
                    store.applyVoice(capture, taskTitle: task)
                }
                .buttonStyle(.borderedProminent)
                .disabled(capture.included.isEmpty)
            } else if capture.state == .idle {
                if capture.index < 2 { Button("Next") { capture.next() } }
                Button("Review") { capture.message = nil; capture.reviewing = true }
                    .disabled(capture.included.isEmpty && capture.answers.allSatisfy { $0.trimmed.isEmpty })
            } else {
                Button("Cancel Operation") { capture.cancelOperation() }
            }
        }
    }
}
