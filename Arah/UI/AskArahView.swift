import SwiftUI

struct AskArahView: View {
    @Environment(AppStore.self) private var store
    @Bindable var session: AskArahSession
    @FocusState private var inputFocused: Bool
    @State private var showMoreQuestions = false
    @State private var showFilterEditor = false
    @State private var draftSubject = ""
    @State private var collapsedSections: Set<String> = []

    private var hasActiveContent: Bool {
        session.answer != nil || session.clarificationMessage != nil || session.isInterpreting
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            quietHeader
                .padding(.horizontal, 22)
                .padding(.top, 18)
                .padding(.bottom, 10)

            questionComposer
                .padding(.horizontal, 22)
                .padding(.bottom, session.voiceState != .idle || session.statusMessage != nil ? 8 : 12)

            if session.voiceState != .idle {
                listeningStrip
                    .padding(.horizontal, 22)
                    .padding(.bottom, 8)
            }

            if let msg = session.statusMessage {
                quietInfoStrip(msg)
                    .padding(.horizontal, 22)
                    .padding(.bottom, 8)
            }

            Divider()

            if hasActiveContent {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if session.isInterpreting {
                            interpretingStrip
                        } else if let message = session.clarificationMessage {
                            clarificationSection(message: message)
                        } else if let answer = session.answer {
                            answerSection(answer)
                        }
                    }
                    .padding(22)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(minHeight: 220, maxHeight: 440)

                Divider()
                footerBar
                    .padding(.horizontal, 22)
                    .padding(.vertical, 10)
            } else {
                // Content-fitting first-open view with no dead space
                groupedSuggestionsGrid
                    .padding(22)
            }
        }
        .frame(minWidth: 580, idealWidth: 720, maxWidth: 820)
        .onAppear { inputFocused = true }
    }

    // MARK: - Header & Composer

    private var quietHeader: some View {
        HStack(alignment: .center, spacing: 8) {
            Image(systemName: "location.north.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.teal)
                .rotationEffect(.degrees(45))
                .accessibilityHidden(true)
            Text("Ask Arah")
                .font(.headline.weight(.semibold))
            Spacer()
            Text("Private · Saved records")
                .font(.caption)
                .foregroundStyle(.secondary)
            Button("Done") {
                store.dismissAskArah()
            }
            .keyboardShortcut(.cancelAction)
            .controlSize(.small)
        }
    }

    private var questionComposer: some View {
        HStack(alignment: .bottom, spacing: 8) {
            ZStack(alignment: .topLeading) {
                if session.queryText.isEmpty {
                    Text(session.findModeActive ? "e.g. client contract, pricing, GSA…" : "Ask about your work…")
                        .font(.body)
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 9)
                        .allowsHitTesting(false)
                }

                TextField("", text: $session.queryText, axis: .vertical)
                    .lineLimit(1...3)
                    .font(.body)
                    .textFieldStyle(.plain)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 9)
                    .focused($inputFocused)
                    .onSubmit { submitIfAllowed() }
                    .onChange(of: session.queryText) { _, _ in
                        if session.isQueryDirtyComparedToAnswer {
                            session.cancelSummary()
                            session.localSummary = nil
                        }
                    }
                    .accessibilityLabel(session.findModeActive ? "Reference search term" : "Question for Arah")
            }
            .frame(minHeight: 38)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 9))
            .overlay(
                RoundedRectangle(cornerRadius: 9)
                    .stroke(inputFocused ? Color.teal.opacity(0.65) : Color.secondary.opacity(0.24), lineWidth: inputFocused ? 1.5 : 1)
            )

            // Same height (38pt) and baseline as Ask button
            Button {
                session.toggleVoiceInput()
            } label: {
                Image(systemName: session.voiceState == .listening ? "stop.circle.fill" : "mic")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(session.voiceState == .listening ? Color.red : Color.primary)
                    .frame(width: 38, height: 38)
            }
            .buttonStyle(.bordered)
            .help(session.isSummarizing
                  ? "Finish or cancel summarizing before recording"
                  : (session.voiceState == .listening ? "Stop voice input" : "Speak question (on-device English)"))
            .accessibilityLabel(session.voiceState == .listening ? "Stop recording question" : "Speak question")
            .disabled(session.isSummarizing || session.isInterpreting || session.voiceState == .starting || session.voiceState == .finishing)

            Button {
                submitIfAllowed()
            } label: {
                Text("Ask")
                    .font(.body.weight(.medium))
                    .frame(minWidth: 52, minHeight: 38)
            }
            .buttonStyle(.borderedProminent)
            .tint(.teal)
            .accessibilityLabel("Submit question")
            .disabled(session.voiceState != .idle || session.isInterpreting || (!session.findModeActive && session.queryText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
        }
    }

    private func submitIfAllowed() {
        guard session.voiceState == .idle, !session.isInterpreting else { return }
        if !session.findModeActive && session.queryText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return
        }
        store.submitAskArahQuestion()
        showMoreQuestions = false
        inputFocused = false
    }

    private var listeningStrip: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(Color.red)
                .frame(width: 8, height: 8)
                .accessibilityHidden(true)
            Text(listeningLabel)
                .font(.caption.weight(.medium))
            if !session.liveTranscript.isEmpty {
                Text(session.liveTranscript)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            if session.voiceState == .listening {
                Button("Stop") { session.stopVoiceInput() }
                    .controlSize(.mini)
            }
            Button("Cancel") { session.cancelVoiceInput() }
                .controlSize(.mini)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
    }

    private var interpretingStrip: some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small)
            Text("Interpreting question on this Mac…")
                .font(.callout)
                .foregroundStyle(.secondary)
            Spacer()
            Button("Cancel") { session.cancelInterpretation() }
                .controlSize(.small)
        }
        .padding(.vertical, 8)
    }

    private var listeningLabel: String {
        switch session.voiceState {
        case .starting: return "Starting microphone…"
        case .listening: return "Listening — edit before asking"
        case .finishing: return "Finishing transcript…"
        case .idle: return ""
        }
    }

    private func quietInfoStrip(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "info.circle")
                .foregroundStyle(.secondary)
                .font(.caption)
            Text(text)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
    }

    // MARK: - First-Open Adaptive Suggestions (Plan · Reflect · Find)

    private var groupedSuggestionsGrid: some View {
        VStack(alignment: .leading, spacing: 14) {
            if session.findModeActive {
                HStack(spacing: 8) {
                    Image(systemName: "books.vertical")
                        .foregroundStyle(.teal)
                    Text("Type a client, topic, or filename above and press Return — or leave blank to browse all references.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }

            HStack(alignment: .top, spacing: 18) {
                ForEach(AskIntentGroup.allCases) { group in
                    let groupIntents = AskIntent.allCases.filter { $0.group == group }
                    VStack(alignment: .leading, spacing: 7) {
                        Text(group.rawValue.uppercased())
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .tracking(0.6)

                        ForEach(groupIntents) { intent in
                            Button {
                                triggerSuggestion(intent)
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: intent.systemImage)
                                        .font(.caption)
                                        .foregroundStyle(.teal)
                                        .frame(width: 15)
                                    Text(intent.suggestionTitle)
                                        .font(.callout)
                                        .foregroundStyle(.primary)
                                        .multilineTextAlignment(.leading)
                                    Spacer(minLength: 2)
                                }
                                .padding(.vertical, 6)
                                .padding(.horizontal, 8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 7))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            Text("Try asking “What did I finish yesterday?” or “Which goals need attention?”")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
    }

    private func triggerSuggestion(_ intent: AskIntent) {
        showMoreQuestions = false
        if intent == .findReference {
            session.cancelActiveWork()
            session.findModeActive = true
            session.queryText = ""
            session.answer = nil
            session.clarificationMessage = nil
            session.localSummary = nil
            inputFocused = true
        } else {
            let q = AskQuery.preset(intent, today: store.todayDay, calendar: store.calendar)
            session.queryText = intent.sampleQuestion
            store.runAskArah(query: q, rawSubmittedInput: intent.sampleQuestion, isFilterModified: false)
        }
    }

    // MARK: - Clarification View

    private func clarificationSection(message: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(message)
                .font(.headline)

            VStack(spacing: 0) {
                ForEach(Array(session.clarificationChoices.enumerated()), id: \.offset) { idx, choice in
                    if idx > 0 { Divider() }
                    Button {
                        let raw = session.queryText.trimmingCharacters(in: .whitespacesAndNewlines)
                        store.runAskArah(query: choice, rawSubmittedInput: raw, isFilterModified: true)
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: choice.intent.systemImage)
                                .foregroundStyle(.teal)
                                .frame(width: 18)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(choiceLabel(for: choice))
                                    .font(.callout.weight(.medium))
                                    .foregroundStyle(.primary)
                                if let period = choice.period {
                                    Text("\(period.start.stringValue) – \(period.end.stringValue) · WIB")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                } else if choice.allDates {
                                    Text("All dates")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.vertical, 9)
                        .padding(.horizontal, 6)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func choiceLabel(for choice: AskQuery) -> String {
        if let s = choice.subject, !s.isEmpty {
            return "\(choice.intent.buttonTitle) · \(s) only"
        }
        return "\(choice.intent.buttonTitle) · All records"
    }

    // MARK: - Answer Layout (Strong Factual Headline + Resolved Scope Line)

    private func answerSection(_ answer: AskAnswer) -> some View {
        VStack(alignment: .leading, spacing: 15) {
            // Crisp answer headline with resolved scope directly below (no duplicate question echo!)
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Text(answer.summary)
                        .font(.title2.weight(.semibold))
                    Spacer()
                    Button(showFilterEditor ? "Hide filters" : "Edit filters") {
                        draftSubject = answer.query.subject ?? ""
                        showFilterEditor.toggle()
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                }

                filterStrip(answer: answer)

                if showFilterEditor, let active = session.activeQuery {
                    inlineFilterEditor(active: active, answer: answer)
                }

                if let caveat = answer.caveat {
                    Text(caveat)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.top, 2)
                }
            }

            if answer.hasPendingDraftWarning {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(Color(red: 0.78, green: 0.56, blue: 0.16))
                        .font(.caption)
                    Text("Only saved records were searched. Some drafts have unsaved edits.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            }

            if session.isSummarizing {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("Summarizing locally on this Mac…")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Cancel") { session.cancelSummary() }
                        .controlSize(.small)
                }
                .padding(12)
                .background(Color.teal.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
            } else if let summary = session.localSummary {
                onDeviceSummaryCard(summary, bundle: answer.excerptBundle())
            }

            if !answer.widenOptions.isEmpty {
                HStack(spacing: 8) {
                    ForEach(answer.widenOptions) { opt in
                        Button {
                            store.runAskArah(query: opt.query, rawSubmittedInput: answer.rawSubmittedInput, isFilterModified: true)
                        } label: {
                            Label(opt.label, systemImage: opt.systemImage)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }

            let citationMap = answer.excerptBundle().numberMap
            ForEach(answer.sections) { section in
                sourceSectionView(section, citationMap: citationMap)
            }
        }
    }

    private func filterStrip(answer: AskAnswer) -> some View {
        HStack(spacing: 8) {
            Text(answer.displayScopeSummary)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)

            if answer.isFilterModified {
                StatusPill(text: "Filtered", color: .teal)
            }

            if let subject = answer.query.subject, !subject.isEmpty {
                Button {
                    var next = answer.query
                    next.subject = nil
                    store.runAskArah(query: next, rawSubmittedInput: answer.rawSubmittedInput, isFilterModified: true)
                } label: {
                    HStack(spacing: 3) {
                        Text(subject)
                        Image(systemName: "xmark")
                            .font(.system(size: 8, weight: .bold))
                    }
                    .font(.caption2)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Color.secondary.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove filter \(subject)")
            }
        }
    }

    private func inlineFilterEditor(active: AskQuery, answer: AskAnswer) -> some View {
        HStack(spacing: 10) {
            TextField("Subject filter (optional)", text: $draftSubject)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 200)
                .onSubmit {
                    applySubjectFilter(active: active, answer: answer)
                }

            Button("Apply") {
                applySubjectFilter(active: active, answer: answer)
            }
            .controlSize(.small)

            if active.intent == .annualGoals || active.intent == .goalsNeedingAttention {
                Toggle("Include archived", isOn: Binding(
                    get: { active.includeArchived },
                    set: { val in
                        var next = active
                        next.includeArchived = val
                        store.runAskArah(query: next, rawSubmittedInput: answer.rawSubmittedInput, isFilterModified: true)
                    }
                ))
                .toggleStyle(.checkbox)
                .font(.caption)
            }

            if active.period != nil && !active.allDates && active.intent != .findReference && active.intent != .goalsNeedingAttention {
                Button("All dates") {
                    var next = active
                    next.period = nil
                    next.allDates = true
                    store.runAskArah(query: next, rawSubmittedInput: answer.rawSubmittedInput, isFilterModified: true)
                }
                .controlSize(.small)
            }
        }
        .padding(10)
        .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
    }

    private func applySubjectFilter(active: AskQuery, answer: AskAnswer) {
        var next = active
        let t = draftSubject.trimmingCharacters(in: .whitespacesAndNewlines)
        next.subject = t.isEmpty ? nil : t
        store.runAskArah(query: next, rawSubmittedInput: answer.rawSubmittedInput, isFilterModified: true)
    }

    private func onDeviceSummaryCard(_ summary: AskLocalSummary, bundle: AskExcerptBundle) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("On-device summary · \(summary.selectedCount) of \(summary.totalCount) records")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.teal)
            Text(summary.text)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 6) {
                Text("Citations:")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                ForEach(summary.citedSourceIDs, id: \.self) { id in
                    if let item = bundle.selectedItems.first(where: { $0.id == id }),
                       let num = bundle.numberMap[id] {
                        Button("[\(num)] \(item.title.prefix(24))") {
                            store.openAskSource(item.target)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.teal.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.teal.opacity(0.22), lineWidth: 1)
        )
    }

    private func sourceSectionView(_ section: AskAnswerSection, citationMap: [String: Int]) -> some View {
        let isCollapsed = collapsedSections.contains(section.id)
        return VStack(alignment: .leading, spacing: 6) {
            Button {
                if isCollapsed { collapsedSections.remove(section.id) }
                else { collapsedSections.insert(section.id) }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 12)
                    Text(section.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Spacer()
                    Text("\(section.items.count)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if let note = section.note, !isCollapsed {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 18)
            }

            if !isCollapsed {
                VStack(spacing: 0) {
                    ForEach(Array(section.items.enumerated()), id: \.element.id) { idx, item in
                        if idx > 0 {
                            Divider().padding(.leading, 18)
                        }
                        AskSourceRow(item: item, citationNumber: citationMap[item.id]) {
                            store.openAskSource(item.target)
                        }
                    }
                }
                .padding(.leading, 18)
            }
        }
    }

    // MARK: - Footer Bar

    private var footerBar: some View {
        VStack(alignment: .leading, spacing: 10) {
            if showMoreQuestions {
                groupedSuggestionsGrid
            }
            HStack {
                Button {
                    showMoreQuestions.toggle()
                } label: {
                    Label(showMoreQuestions ? "Hide questions" : "More questions", systemImage: showMoreQuestions ? "chevron.down" : "chevron.up")
                        .font(.caption)
                }
                .buttonStyle(.borderless)

                Spacer()

                if AskSummarizer.available, let answer = session.answer, answer.totalMatchCount > 0 {
                    Button {
                        session.summarizeLocally()
                    } label: {
                        Label("Summarize locally", systemImage: "text.alignleft")
                            .font(.caption)
                    }
                    .controlSize(.small)
                    .disabled(session.isSummarizing || session.voiceState != .idle || session.isQueryDirtyComparedToAnswer)
                    .help(session.isQueryDirtyComparedToAnswer
                          ? "Press Ask to run your edited question before summarizing"
                          : "Condense displayed records on-device")
                }
            }
        }
    }
}

private struct AskSourceRow: View {
    let item: AskSourceItem
    let citationNumber: Int?
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                if let citationNumber {
                    Text("[\(citationNumber)]")
                        .font(.caption2.monospacedDigit().weight(.medium))
                        .foregroundStyle(.teal)
                        .frame(width: 24, alignment: .leading)
                }

                if item.isException {
                    StatusPill(text: item.badge, color: item.badge == "Overdue" || item.badge == "Blocker" ? .red : .orange)
                } else {
                    Text(item.badge)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 58, alignment: .leading)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(.callout)
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    if !item.detail.isEmpty {
                        Text(item.detail)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 8)

                Image(systemName: "chevron.right")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .padding(.vertical, 7)
            .padding(.horizontal, 8)
            .background(isHovered ? Color.secondary.opacity(0.08) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in isHovered = hovering }
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens this record")
    }
}
