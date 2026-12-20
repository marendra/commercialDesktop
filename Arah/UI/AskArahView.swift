import SwiftUI

struct AskArahView: View {
    @Environment(AppStore.self) private var store
    @Bindable var session: AskArahSession
    @FocusState private var inputFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            inputBar
            quickQuestionChips

            if let msg = session.statusMessage {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "info.circle")
                        .foregroundStyle(.secondary)
                    Text(msg)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            }

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let message = session.clarificationMessage {
                        clarificationView(message: message)
                    } else if let answer = session.answer {
                        answerView(answer)
                    } else {
                        emptyStateView
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: 260, maxHeight: 460)
        }
        .padding(20)
        .frame(width: 660)
        .onAppear { inputFocused = true }
    }

    private var header: some View {
        HStack {
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .foregroundStyle(.teal)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Ask Arah")
                        .font(.title3.weight(.semibold))
                    Text("Private read-only answers from your saved vault · Asia/Jakarta (WIB)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            Button("Done") {
                store.dismissAskArah()
            }
            .keyboardShortcut(.cancelAction)
        }
    }

    private var inputBar: some View {
        HStack(spacing: 8) {
            TextField("Ask a question (e.g. What decisions did I make last week?)", text: $session.queryText)
                .textFieldStyle(.roundedBorder)
                .focused($inputFocused)
                .onSubmit {
                    store.submitAskArahQuestion()
                }
                .accessibilityLabel("Question for Arah")

            Button {
                session.toggleVoiceInput()
            } label: {
                Image(systemName: session.voiceState == .listening ? "stop.circle.fill" : "mic")
                    .foregroundStyle(session.voiceState == .listening ? .red : .primary)
            }
            .help(session.voiceState == .listening ? "Stop voice input" : "Speak question (on-device English)")
            .accessibilityLabel(session.voiceState == .listening ? "Stop recording question" : "Speak question")
            .disabled(session.voiceState == .starting || session.voiceState == .finishing)

            Button("Ask") {
                store.submitAskArahQuestion()
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(session.queryText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    private var quickQuestionChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(AskIntent.allCases) { intent in
                    let isActive = session.activeQuery?.intent == intent
                    Button {
                        let q = AskQuery.preset(intent, today: store.todayDay, calendar: store.calendar)
                        session.queryText = intent.sampleQuestion
                        store.runAskArah(query: q)
                    } label: {
                        Label(intent.buttonTitle, systemImage: intent.systemImage)
                            .font(.caption)
                    }
                    .buttonStyle(.bordered)
                    .tint(isActive ? .teal : .secondary)
                    .controlSize(.small)
                }
            }
        }
    }

    private var emptyStateView: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Try asking in plain English")
                .font(.subheadline.weight(.semibold))
            Text("Use the question buttons above, type a question, or press the microphone button. Arah never starts the microphone automatically and keeps all questions and records inside the app.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 12)
    }

    private func clarificationView(message: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(message)
                .font(.callout.weight(.medium))
            Text("Choose which view you meant:")
                .font(.caption)
                .foregroundStyle(.secondary)
            ForEach(Array(session.clarificationChoices.enumerated()), id: \.offset) { _, choice in
                Button {
                    store.runAskArah(query: choice)
                } label: {
                    HStack {
                        Image(systemName: choice.intent.systemImage)
                            .foregroundStyle(.teal)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(choice.intent.buttonTitle)
                                .font(.callout.weight(.medium))
                                .foregroundStyle(.primary)
                            if let s = choice.subject {
                                Text("Subject: \(s)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    .padding(8)
                    .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func answerView(_ answer: AskAnswer) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            // Visible active query interpretation so the user can always verify/correct it
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(answer.headline)
                        .font(.headline)
                    Spacer()
                    Text(answer.periodLabel)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Text(answer.summary)
                    .font(.body)

                if let active = session.activeQuery {
                    HStack(spacing: 8) {
                        StatusPill(text: active.intent.buttonTitle, color: .teal)
                        if let subject = active.subject, !subject.isEmpty {
                            Button {
                                var cleared = active
                                cleared.subject = nil
                                store.runAskArah(query: cleared)
                            } label: {
                                Label("Subject: \(subject) ×", systemImage: "line.3.horizontal.decrease.circle")
                                    .font(.caption2)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }
                        if active.intent == .annualGoals || active.intent == .goalsNeedingAttention {
                            Toggle("Include archived", isOn: Binding(
                                get: { active.includeArchived },
                                set: { val in
                                    var updated = active
                                    updated.includeArchived = val
                                    store.runAskArah(query: updated)
                                }
                            ))
                            .toggleStyle(.checkbox)
                            .font(.caption2)
                        }
                        Spacer()
                        if AskSummarizer.available && answer.totalMatchCount > 0 {
                            Button {
                                session.summarizeLocally()
                            } label: {
                                Label(session.isSummarizing ? "Summarizing…" : "Summarize locally", systemImage: "text.alignleft")
                                    .font(.caption2)
                            }
                            .controlSize(.mini)
                            .disabled(session.isSummarizing)
                        }
                    }
                }
            }

            if answer.hasPendingDraftWarning {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text("You have unsaved drafts. Answers only search saved records and may be incomplete.")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.09), in: RoundedRectangle(cornerRadius: 8))
            }

            if let localSummary = session.localSummary {
                GroupBox {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("On-device Summary (verify against records below)", systemImage: "cpu")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.teal)
                        Text(localSummary.text)
                            .font(.callout)
                        Text("Grounded in \(localSummary.citedSourceIDs.count) validated source(s).")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .padding(4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            if let caveat = answer.caveat {
                Text(caveat)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if answer.canBroadenSearch, let active = session.activeQuery {
                Button {
                    store.runAskArah(query: AskArahEngine.broaden(active, today: store.todayDay, calendar: store.calendar))
                } label: {
                    Label("Broaden search", systemImage: "arrow.up.left.and.arrow.down.right")
                }
                .controlSize(.small)
            }

            ForEach(answer.sections) { section in
                VStack(alignment: .leading, spacing: 6) {
                    Text(section.title)
                        .font(.subheadline.weight(.semibold))
                    if let note = section.note {
                        Text(note)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(section.items) { item in
                        Button {
                            store.openAskSource(item.target)
                        } label: {
                            HStack(alignment: .top, spacing: 8) {
                                StatusPill(text: item.badge, color: badgeColor(item.badge))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.title)
                                        .font(.callout)
                                        .foregroundStyle(.primary)
                                        .multilineTextAlignment(.leading)
                                        .lineLimit(2)
                                    Text(item.detail)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(8)
                            .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func badgeColor(_ badge: String) -> Color {
        switch badge {
        case "Overdue", "Blocker": return .red
        case "Needs attention", "Paused": return .orange
        case "Done", "Completed", "Priority", "Decision": return .teal
        default: return .secondary
        }
    }
}
