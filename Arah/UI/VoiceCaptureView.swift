import SwiftUI

struct VoiceCaptureView: View {
    @Environment(AppStore.self) private var store
    @Bindable var session: VoiceCaptureSession
    @FocusState private var transcriptFocused: Bool

    private var activeGoals: [Goal] {
        store.goals.filter { !$0.isArchived }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    private var destinationBinding: Binding<VoiceCaptureDestination> {
        Binding(
            get: {
                guard let dest = session.draft?.destination else { return .journal(.observation) }
                switch dest {
                case .journal: return .journal(.observation)
                case .task: return .task
                case .libraryNote: return .libraryNote
                case .askArah: return .askArah
                }
            },
            set: { session.switchDestination($0) }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.horizontal, 22)
                .padding(.top, 18)
                .padding(.bottom, 12)

            transcriptComposer
                .padding(.horizontal, 22)
                .padding(.bottom, 12)

            if session.voiceState != .idle {
                listeningStrip
                    .padding(.horizontal, 22)
                    .padding(.bottom, 10)
            }

            if let error = session.errorMessage {
                statusBanner(text: error, tint: .red, icon: "exclamationmark.triangle.fill")
                    .padding(.horizontal, 22)
                    .padding(.bottom, 10)
            } else if let status = session.statusMessage {
                statusBanner(text: status, tint: .teal, icon: "checkmark.circle.fill")
                    .padding(.horizontal, 22)
                    .padding(.bottom, 10)
            }

            Divider()

            if let draft = session.draft {
                ScrollView {
                    previewSection(draft)
                        .padding(22)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(minHeight: 220, maxHeight: 380)

                Divider()
                footerBar(draft)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 12)
            } else {
                quickExamples
                    .padding(22)
            }
        }
        .frame(minWidth: 560, idealWidth: 660, maxWidth: 760)
        .onAppear { transcriptFocused = true }
        .confirmationDialog(
            "Discard this voice note?",
            isPresented: $session.showDiscardConfirmation,
            titleVisibility: .visible
        ) {
            Button("Discard", role: .destructive) {
                store.dismissVoiceCapture()
            }
            Button("Keep Editing", role: .cancel) {}
        } message: {
            Text("Nothing has been saved to your vault yet.")
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .center, spacing: 8) {
            Image(systemName: "location.north.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.teal)
                .rotationEffect(.degrees(45))
                .accessibilityHidden(true)
            Text("Voice Capture")
                .font(.headline.weight(.semibold))
            Spacer()
            Text("Private · On-device")
                .font(.caption)
                .foregroundStyle(.secondary)
            Button("Close") { requestClose() }
                .keyboardShortcut(.cancelAction)
                .controlSize(.small)
        }
    }

    // MARK: - Transcript Composer

    private var transcriptComposer: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextEditor(text: $session.transcript)
                .font(.body)
                .focused($transcriptFocused)
                .scrollContentBackground(.hidden)
                .padding(8)
                .frame(minHeight: 74, maxHeight: 110)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color(nsColor: .textBackgroundColor))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(session.voiceState == .listening ? Color.red.opacity(0.6) : Color.secondary.opacity(0.25), lineWidth: 1)
                )
                .overlay(alignment: .topLeading) {
                    if session.transcript.isEmpty {
                        Text("Tap Record and speak freely, or type a note, task, reference, or question…")
                            .font(.body)
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 13)
                            .padding(.vertical, 10)
                            .allowsHitTesting(false)
                    }
                }
                .accessibilityLabel("Voice transcript")

            HStack(spacing: 10) {
                Button {
                    session.toggleRecording()
                } label: {
                    Label(
                        session.voiceState == .listening ? "Stop" : (session.voiceState == .starting ? "Starting…" : "Record"),
                        systemImage: session.voiceState == .listening ? "stop.fill" : "mic.fill"
                    )
                    .frame(minWidth: 96, minHeight: 28)
                }
                .buttonStyle(.borderedProminent)
                .tint(session.voiceState == .listening ? .red : .teal)
                .disabled(session.voiceState == .starting || session.voiceState == .finishing || session.isInterpreting || session.isPolishing || session.isSaving)
                .accessibilityLabel(session.voiceState == .listening ? "Stop recording" : "Start on-device recording")
                .help("Manual on-device recording — audio never leaves this Mac")

                if session.voiceState == .listening || session.voiceState == .starting {
                    Button("Cancel", role: .cancel) {
                        session.cancelRecording()
                    }
                    .controlSize(.regular)
                }

                Spacer()

                if session.isInterpreting {
                    ProgressView()
                        .controlSize(.small)
                    Text("Understanding…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Button {
                    session.analyzeTranscript(today: store.todayDay, goals: store.goals, calendar: store.calendar)
                } label: {
                    Label(session.draft == nil ? "Preview" : "Re-parse", systemImage: "sparkles")
                        .frame(minHeight: 28)
                }
                .buttonStyle(.bordered)
                .disabled(session.voiceState != .idle || session.isInterpreting || session.transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .help("Classify and preview without saving to your vault yet")
            }
        }
    }

    private var listeningStrip: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(Color.red)
                .frame(width: 8, height: 8)
            Text(session.voiceState == .finishing ? "Finishing transcript…" : "Listening locally in English…")
                .font(.caption.weight(.medium))
                .foregroundStyle(.primary)
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
    }

    private func statusBanner(text: String, tint: Color, icon: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon)
                .font(.caption)
                .foregroundStyle(tint)
                .padding(.top, 2)
            Text(text)
                .font(.caption)
                .foregroundStyle(.primary)
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(tint.opacity(0.09), in: RoundedRectangle(cornerRadius: 8))
    }

    // MARK: - First-Open Guidance

    private var quickExamples: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Try saying")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 8) {
                exampleRow(icon: "book.pages", label: "Journal", sample: "“Log a decision about Medco: send revised pilot pricing Friday.”")
                exampleRow(icon: "checkmark.circle", label: "Task", sample: "“Add a task to call Budi tomorrow at 9:30 am.”")
                exampleRow(icon: "books.vertical", label: "Knowledge Base", sample: "“Save a library reference for ABC: annual CPI cap on MSA.”")
                exampleRow(icon: "sparkles", label: "Ask Arah", sample: "“What did we decide about Medco last week?”")
            }

            Text("Nothing saves until you review and press Save.")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func exampleRow(icon: String, label: String, sample: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: icon)
                .font(.caption)
                .foregroundStyle(.teal)
                .frame(width: 16)
            Text(label)
                .font(.caption.weight(.semibold))
                .frame(width: 96, alignment: .leading)
            Text(sample)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Editable Preview

    private func previewSection(_ draft: VoiceCaptureDraft) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Picker("Save to", selection: destinationBinding) {
                    ForEach(VoiceCaptureDestination.pickerCases, id: \.self) { option in
                        Label(option.displayName, systemImage: option.systemImage).tag(option)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .accessibilityLabel("Destination")

                Spacer()

                Text(draft.source == .onDeviceModel ? "On-device model" : "Local parser")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Color.secondary.opacity(0.12), in: Capsule())
            }

            if !draft.warnings.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(draft.warnings, id: \.self) { warning in
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: "info.circle")
                                .font(.caption)
                                .foregroundStyle(.orange)
                                .padding(.top, 1)
                            Text(warning)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            }

            switch draft.destination {
            case .journal:
                journalFields
            case .task:
                taskFields
            case .libraryNote:
                libraryFields
            case .askArah:
                askArahFields
            }

            if draft.destination != .askArah && !activeGoals.isEmpty {
                goalLinkSection(draft)
            }
        }
    }

    private var journalFields: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Picker("Type", selection: Binding(
                    get: { session.draft?.destination.journalType ?? .observation },
                    set: { type in
                        guard var d = session.draft else { return }
                        d.destination = .journal(type)
                        session.draft = d
                    }
                )) {
                    ForEach(EntryType.freeformTypes, id: \.self) { type in
                        Text(type.displayName).tag(type)
                    }
                }
                .frame(maxWidth: 200)

                DatePicker("Date", selection: dayBinding(for: \.entryDay), displayedComponents: .date)
                    .labelsHidden()
                Text("WIB")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
            }

            TextEditor(text: draftBodyBinding)
                .font(.body)
                .frame(minHeight: 84, maxHeight: 150)
                .padding(6)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.secondary.opacity(0.25)))
                .accessibilityLabel("Journal entry body")
        }
    }

    private var taskFields: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("Task title", text: draftTitleBinding)
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel("Task title")

            HStack(spacing: 12) {
                Toggle("Plan date", isOn: Binding(
                    get: { session.draft?.plannedDay != nil },
                    set: { enabled in
                        guard var d = session.draft else { return }
                        d.plannedDay = enabled ? (d.plannedDay ?? store.todayDay) : nil
                        if !enabled {
                            d.startMinutes = nil
                            d.endMinutes = nil
                        }
                        session.draft = d
                    }
                ))

                if session.draft?.plannedDay != nil {
                    DatePicker(
                        "Planned date",
                        selection: Binding(
                            get: {
                                let day = session.draft?.plannedDay ?? store.todayDay
                                return store.calendar.startOfDay(for: day)
                            },
                            set: { date in
                                guard var d = session.draft else { return }
                                d.plannedDay = store.calendar.localDay(from: date)
                                session.draft = d
                            }
                        ),
                        displayedComponents: .date
                    )
                    .labelsHidden()

                    if let start = session.draft?.startMinutes {
                        Text(formatTime(start))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.teal)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.teal.opacity(0.12), in: Capsule())
                        Button("Clear time") {
                            guard var d = session.draft else { return }
                            d.startMinutes = nil
                            d.endMinutes = nil
                            session.draft = d
                        }
                        .buttonStyle(.borderless)
                        .font(.caption)
                    }
                }
                Spacer()
            }

            TextField("Optional details", text: draftBodyBinding, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(2...4)
        }
    }

    private var libraryFields: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                TextField("Reference title", text: draftTitleBinding)
                    .textFieldStyle(.roundedBorder)
                Picker("Category", selection: Binding(
                    get: { session.draft?.category ?? "General" },
                    set: { cat in
                        guard var d = session.draft else { return }
                        d.category = cat
                        session.draft = d
                    }
                )) {
                    ForEach(VoiceCaptureParser.allowedCategories, id: \.self) { category in
                        Text(category).tag(category)
                    }
                }
                .frame(width: 140)
            }

            Toggle("Pin reference", isOn: Binding(
                get: { session.draft?.isPinned ?? false },
                set: { pinned in
                    guard var d = session.draft else { return }
                    d.isPinned = pinned
                    session.draft = d
                }
            ))
            .font(.caption)

            TextEditor(text: draftBodyBinding)
                .font(.body)
                .frame(minHeight: 84, maxHeight: 150)
                .padding(6)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.secondary.opacity(0.25)))
                .accessibilityLabel("Reference body")
        }
    }

    private var askArahFields: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("This looks like a question for Ask Arah (read-only search).")
                .font(.caption)
                .foregroundStyle(.secondary)
            TextField("Question", text: draftBodyBinding, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(2...4)
        }
    }

    private func goalLinkSection(_ draft: VoiceCaptureDraft) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(draft.destination == .task ? "Goal (optional, one)" : "Link goals (optional)")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 120, maximum: 220), spacing: 6)], alignment: .leading, spacing: 6) {
                ForEach(activeGoals.prefix(12)) { goal in
                    let selected = draft.resolvedGoalIDs.contains(goal.id)
                    Button {
                        if draft.destination == .task {
                            guard var d = session.draft else { return }
                            d.resolvedGoalIDs = selected ? [] : [goal.id]
                            session.draft = d
                        } else {
                            session.toggleGoal(goal.id)
                        }
                    } label: {
                        Text(goal.title)
                            .font(.caption)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(selected ? Color.teal.opacity(0.2) : Color.secondary.opacity(0.1), in: Capsule())
                            .overlay(
                                Capsule().strokeBorder(selected ? Color.teal : Color.clear, lineWidth: 1)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - Footer

    private func footerBar(_ draft: VoiceCaptureDraft) -> some View {
        HStack(spacing: 10) {
            if draft.destination != .askArah && EnglishCoach.available {
                Button {
                    session.polishEnglish()
                } label: {
                    if session.isPolishing {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("Polish English", systemImage: "text.badge.checkmark")
                    }
                }
                .buttonStyle(.bordered)
                .disabled(session.isPolishing || session.isSaving || session.voiceState != .idle)
                .help("Lightly proofread English on-device without inventing details")
            }

            Spacer()

            Button("Cancel") { requestClose() }
                .buttonStyle(.bordered)

            Button {
                Task { await store.commitVoiceCapture(session) }
            } label: {
                Text(draft.destination == .askArah ? "Open in Ask Arah" : "Save to \(draft.destination.displayName)")
            }
            .buttonStyle(.borderedProminent)
            .tint(.teal)
            .keyboardShortcut(.return, modifiers: .command)
            .disabled(session.isSaving || session.isInterpreting || session.voiceState != .idle)
        }
    }

    // MARK: - Helpers

    private func requestClose() {
        if session.hasUnsavedContent && !session.isSaving {
            session.showDiscardConfirmation = true
        } else {
            store.dismissVoiceCapture()
        }
    }

    private var draftTitleBinding: Binding<String> {
        Binding(
            get: { session.draft?.title ?? "" },
            set: { value in
                guard var d = session.draft else { return }
                d.title = value
                session.draft = d
            }
        )
    }

    private var draftBodyBinding: Binding<String> {
        Binding(
            get: { session.draft?.body ?? "" },
            set: { value in
                guard var d = session.draft else { return }
                d.body = value
                session.draft = d
            }
        )
    }

    private func dayBinding(for keyPath: WritableKeyPath<VoiceCaptureDraft, LocalDay>) -> Binding<Date> {
        Binding(
            get: {
                let day = session.draft?[keyPath: keyPath] ?? store.todayDay
                return store.calendar.startOfDay(for: day)
            },
            set: { date in
                guard var d = session.draft else { return }
                d[keyPath: keyPath] = store.calendar.localDay(from: date)
                session.draft = d
            }
        )
    }

    private func formatTime(_ minutes: Int) -> String {
        String(format: "%02d:%02d WIB", minutes / 60, minutes % 60)
    }
}
