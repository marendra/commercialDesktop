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
        session.answer != nil || session.clarificationMessage != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            quietHeader
                .padding(.horizontal, 24)
                .padding(.top, 20)
                .padding(.bottom, 14)

            questionComposer
                .padding(.horizontal, 24)
                .padding(.bottom, session.voiceState != .idle || session.statusMessage != nil ? 10 : 14)

            if session.voiceState != .idle {
                listeningStrip
                    .padding(.horizontal, 24)
                    .padding(.bottom, 10)
            }

            if let msg = session.statusMessage {
                quietInfoStrip(msg)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 10)
            }

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let message = session.clarificationMessage {
                        clarificationSection(message: message)
                    } else if let answer = session.answer {
                        answerSection(answer)
                    } else {
                        groupedSuggestionsGrid
                    }
                }
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: 250, maxHeight: 460)

            if hasActiveContent {
                Divider()
                footerBar
                    .padding(.horizontal, 24)
                    .padding(.vertical, 12)
            }
        }
        .frame(minWidth: 620, idealWidth: 740, maxWidth: 820)
        .onAppear { inputFocused = true }
    }

    // MARK: - Header & Composer

    private var quietHeader: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: "location.north.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.teal)
                .rotationEffect(.degrees(45))
                .accessibilityHidden(true)
            Text("Ask Arah")
                .font(.title3.weight(.semibold))
            Spacer()
            Text("Private · Saved records")
                .font(.caption)
                .foregroundStyle(.secondary)
            Button("Done") {
                store.dismissAskArah()
            }
            .keyboardShortcut(.cancelAction)
            .controlSize(.regular)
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
                    .onSubmit {
                        submitIfAllowed()
                    }
                    .onChange(of: session.queryText) { _, _ in
                        // Clear stale generated summary when user edits the question without submitting.
                        if session.isQueryDirtyComparedToAnswer {
                            session.cancelSummary()
                            session.localSummary = nil
                        }
                    }
                    .accessibilityLabel(session.findModeActive ? "Reference search term" : "Question for Arah")
            }
            .frame(minHeight: 38)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(inputFocused ? Color.teal.opacity(0.65) : Color.secondary.opacity(0.24), lineWidth: inputFocused ? 1.5 : 1)
            )

            Button {
                session.toggleVoiceInput()
            } label: {
                Image(systemName: session.voiceState == .listening ? "stop.circle.fill" : "mic")
                    .font(.body)
                    .foregroundStyle(session.voiceState == .listening ? Color.red : Color.primary)
                    .frame(width: 34, height: 34)
            }
            .buttonStyle(.bordered)
            .help(session.isSummarizing
                  ? "Finish or cancel summarizing before recording"
                  : (session.voiceState == .listening ? "Stop voice input" : "Speak question (on-device English)"))
            .accessibilityLabel(session.voiceState == .listening ? "Stop recording question" : "Speak question")
            .disabled(session.isSummarizing || session.voiceState == .starting || session.voiceState == .finishing)

            Button("Ask") {
                submitIfAllowed()
            }
            .buttonStyle(.borderedProminent)
            .tint(.teal)
            .controlSize(.large)
            .disabled(session.voiceState != .idle || (!session.findModeActive && session.queryText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
        }
    }

    private func submitIfAllowed() {
        guard session.voiceState == .idle else { return }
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
        .padding(.vertical, 8)
        .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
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
        VStack(alignment: .leading, spacing: 18) {
            if session.findModeActive {
                HStack(spacing: 8) {
                    Image(systemName: "books.vertical")
                        .foregroundStyle(.teal)
                    Text("Type a client, topic, or filename above and press Return — or leave blank to browse all references.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }

            HStack(alignment: .top, spacing: 20) {
                ForEach(AskIntentGroup.allCases) { group in
                    let groupIntents = AskIntent.allCases.filter { $0.group == group }
                    VStack(alignment: .leading, spacing: 8) {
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
                                        .frame(width: 16)
                                    Text(intent.suggestionTitle)
                                        .font(.callout)
                                        .foregroundStyle(.primary)
                                        .multilineTextAlignment(.leading)
                                    Spacer(minLength: 4)
                                }
                                .padding(.vertical, 6)
                                .padding(.horizontal, 8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private func triggerSuggestion(_ intent: AskIntent) {
        showMoreQuestions = false
        if intent == .findReference {
            // Focus an empty subject field with a generic placeholder — never run a fake client query!
            session.findModeActive = true
            session.queryText = ""
            session.answer = nil
            session.clarificationMessage = nil
            session.localSummary = nil
            inputFocused = true
        } else {
            let q = AskQuery.preset(intent, today: store.todayDay, calendar: store.calendar)
            session.queryText = intent.sampleQuestion
            store.runAskArah(query: q, submittedQuestion: intent.sampleQuestion)
        }
    }

    // MARK: - Clarification View

    private func clarificationSection(message: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(message)
                .font(.headline)
            Text("Select the question you meant:")
                .font(.caption)
                .foregroundStyle(.secondary)

            VStack(spacing: 0) {
                ForEach(Array(session.clarificationChoices.enumerated()), id: \.offset) { idx, choice in
                    if idx > 0 { Divider() }
                    Button {
                        let submitted = session.queryText.trimmingCharacters(in: .whitespacesAndNewlines)
                        store.runAskArah(query: choice, submittedQuestion: submitted.isEmpty ? choice.intent.buttonTitle : submitted)
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: choice.intent.systemImage)
                                .foregroundStyle(.teal)
                                .frame(width: 18)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(choice.intent.buttonTitle)
                                    .font(.callout.weight(.medium))
                                    .foregroundStyle(.primary)
                                if let s = choice.subject, !s.isEmpty {
                                    Text("Filter: \(s)")
                                        .font(.caption)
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

    // MARK: - Answer Layout (Native Grouped Rows + Citations)

    private func answerSection(_ answer: AskAnswer) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            // Submitted question + editable filter bar
            VStack(alignment: .leading, spacing: 8) {
                Text("“\(answer.submittedQuestion)”")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)

                filterStrip(answer: answer)

                if showFilterEditor, let active = session.activeQuery {
                    inlineFilterEditor(active: active)
                }
            }

            // Concise factual result headline
            VStack(alignment: .leading, spacing: 4) {
                Text(answer.summary)
                    .font(.title3.weight(.semibold))
                if let caveat = answer.caveat {
                    Text(caveat)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            // Quiet unsaved edits notice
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

            // Optional on-device summary state or result (keeps verified records visible below!)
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

            // Explicit widen actions when no matches found
            if !answer.widenOptions.isEmpty {
                HStack(spacing: 8) {
                    ForEach(answer.widenOptions) { opt in
                        Button {
                            store.runAskArah(query: opt.query, submittedQuestion: answer.submittedQuestion)
                        } label: {
                            Label(opt.label, systemImage: opt.systemImage)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }

            // Grouped native source sections with aligned dates & hairline separators
            let citationMap = answer.excerptBundle().numberMap
            ForEach(answer.sections) { section in
                sourceSectionView(section, citationMap: citationMap)
            }
        }
    }

    private func filterStrip(answer: AskAnswer) -> some View {
        HStack(spacing: 8) {
            Text(answer.query.intent.buttonTitle)
                .font(.caption.weight(.medium))
                .foregroundStyle(.teal)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color.teal.opacity(0.12), in: Capsule())

            if let subject = answer.query.subject, !subject.isEmpty {
                Button {
                    var next = answer.query
                    next.subject = nil
                    store.runAskArah(query: next, submittedQuestion: answer.submittedQuestion)
                } label: {
                    HStack(spacing: 4) {
                        Text(subject)
                        Image(systemName: "xmark")
                            .font(.system(size: 8, weight: .bold))
                    }
                    .font(.caption)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.secondary.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove filter \(subject)")
            }

            Text(answer.periodLabel)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)

            Spacer()

            Button(showFilterEditor ? "Hide filters" : "Edit filters") {
                draftSubject = answer.query.subject ?? ""
                showFilterEditor.toggle()
            }
            .buttonStyle(.borderless)
            .font(.caption)
        }
    }

    private func inlineFilterEditor(active: AskQuery) -> some View {
        HStack(spacing: 10) {
            TextField("Subject filter (optional)", text: $draftSubject)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 200)
                .onSubmit {
                    var next = active
                    let t = draftSubject.trimmingCharacters(in: .whitespacesAndNewlines)
                    next.subject = t.isEmpty ? nil : t
                    store.runAskArah(query: next, submittedQuestion: session.answer?.submittedQuestion)
                }

            Button("Apply") {
                var next = active
                let t = draftSubject.trimmingCharacters(in: .whitespacesAndNewlines)
                next.subject = t.isEmpty ? nil : t
                store.runAskArah(query: next, submittedQuestion: session.answer?.submittedQuestion)
            }
            .controlSize(.small)

            if active.intent == .annualGoals || active.intent == .goalsNeedingAttention {
                Toggle("Include archived", isOn: Binding(
                    get: { active.includeArchived },
                    set: { val in
                        var next = active
                        next.includeArchived = val
                        store.runAskArah(query: next, submittedQuestion: session.answer?.submittedQuestion)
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
                    store.runAskArah(query: next, submittedQuestion: session.answer?.submittedQuestion)
                }
                .controlSize(.small)
            }
        }
        .padding(10)
        .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
    }

    private func onDeviceSummaryCard(_ summary: AskLocalSummary, bundle: AskExcerptBundle) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("On-device summary · \(summary.selectedCount) of \(summary.totalCount) records")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.teal)
                Spacer()
            }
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
            .padding(.vertical, 8)
            .padding(.horizontal, 8)
            .background(isHovered ? Color.secondary.opacity(0.08) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovered = hovering
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens this record")
    }
}
