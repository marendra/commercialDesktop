import SwiftUI

enum ReviewPeriodKind: String, CaseIterable, Identifiable {
    case weekly = "Weekly"
    case yearly = "Yearly"
    var id: String { rawValue }
}

struct ReviewView: View {
    @Environment(AppStore.self) private var store
    @State private var periodKind: ReviewPeriodKind = .weekly
    @State private var selectedYear: Int = PlanningCalendar.shared.localDay(from: Date()).year
    @State private var planNextWeekNewTitle = ""
    @State private var planNextWeekDayIndex = 0 // 0 = Monday ... 4 = Friday
    @State private var planNextWeekGoalID: UUID?

    private var weekRange: DateRange {
        store.calendar.weekRange(containing: store.selectedWeekStart)
    }

    private var nextWeekMonday: LocalDay {
        store.calendar.addingDays(7, to: weekRange.start)
    }

    private var activeRange: DateRange {
        switch periodKind {
        case .weekly:
            return weekRange
        case .yearly:
            return store.calendar.yearRange(containing: LocalDay(year: selectedYear, month: 1, day: 1))
        }
    }

    private var reviewStorageDay: LocalDay {
        activeRange.start
    }

    private var reflectionType: EntryType {
        periodKind == .weekly ? .weeklyReflection : .yearlyReflection
    }

    private var nextStepsType: EntryType {
        periodKind == .weekly ? .weeklyNextSteps : .yearlyNextSteps
    }

    private var completedInPeriod: [TaskItem] {
        store.tasks.filter {
            $0.state == .done && !$0.isSkipped &&
            $0.completedAt.map { activeRange.contains(store.calendar.localDay(from: $0)) } == true
        }
    }

    private var remainingCommitments: [TaskItem] {
        store.tasks.filter {
            $0.state == .open && !$0.isSkipped &&
            $0.plannedDay.map { activeRange.contains($0) } == true
        }
    }

    private var entriesInPeriod: [Entry] {
        store.entries.filter {
            activeRange.contains($0.localDay) &&
            ($0.type == .decision || $0.type == .blocker || $0.type == .achievement || $0.type == .observation)
        }
    }

    private var nextWeekDays: [LocalDay] {
        (0..<5).map { store.calendar.addingDays($0, to: nextWeekMonday) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header

                summaryGrid

                ReviewReflectionField(
                    day: reviewStorageDay,
                    type: reflectionType,
                    prompt: periodKind == .weekly ? "Weekly Reflection" : "Yearly Reflection"
                )
                ReviewReflectionField(
                    day: reviewStorageDay,
                    type: nextStepsType,
                    prompt: "Next Steps"
                )

                if periodKind == .weekly {
                    planNextWeekSection
                }
            }
            .padding(28)
            .frame(maxWidth: 880, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
        }
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(periodKind == .weekly ? "Weekly Review" : "Yearly Review")
                    .font(.title.weight(.semibold))
                Text(periodKind == .weekly
                     ? "\(store.calendar.isoWeek(of: weekRange.start).label) · \(weekRange.start.stringValue) to \(weekRange.end.stringValue)"
                     : "\(selectedYear)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Picker("Period", selection: $periodKind) {
                ForEach(ReviewPeriodKind.allCases) { p in
                    Text(p.rawValue).tag(p)
                }
            }
            .pickerStyle(.segmented)
            .frame(width: 170)

            HStack(spacing: 4) {
                Button {
                    if periodKind == .weekly {
                        store.selectedWeekStart = store.calendar.addingDays(-7, to: store.selectedWeekStart)
                    } else {
                        selectedYear -= 1
                    }
                } label: {
                    Image(systemName: "chevron.left")
                }
                Button {
                    if periodKind == .weekly {
                        store.selectedWeekStart = store.calendar.addingDays(7, to: store.selectedWeekStart)
                    } else {
                        selectedYear += 1
                    }
                } label: {
                    Image(systemName: "chevron.right")
                }
            }
            SaveStatusBadge(status: store.saveStatus) {
                Task { await store.flushAllDrafts() }
            }
        }
    }

    private var summaryGrid: some View {
        HStack(alignment: .top, spacing: 16) {
            GroupBox {
                VStack(alignment: .leading, spacing: 8) {
                    Label("Achieved (\(completedInPeriod.count))", systemImage: "checkmark.seal.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.teal)
                    if completedInPeriod.isEmpty {
                        Text("No completed tasks in this period.")
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                        ForEach(completedInPeriod) { task in
                            Button {
                                store.editingTask = task
                            } label: {
                                HStack {
                                    Text(task.title).font(.callout).foregroundStyle(.primary)
                                    Spacer()
                                    if let c = task.completedAt {
                                        Text(store.calendar.localDay(from: c).stringValue)
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(6)
            }
            .frame(maxWidth: .infinity)

            GroupBox {
                VStack(alignment: .leading, spacing: 8) {
                    Label("Decisions, Blockers & Notes (\(entriesInPeriod.count))", systemImage: "signpost.right")
                        .font(.subheadline.weight(.semibold))
                    if entriesInPeriod.isEmpty {
                        Text("No notes recorded in this period.")
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                        ForEach(entriesInPeriod) { entry in
                            Button {
                                store.openJournalEntry(entry.id)
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack {
                                        Text(entry.type.displayName)
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(entry.type == .blocker ? .orange : .teal)
                                        Spacer()
                                        Text(entry.localDay.stringValue)
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }
                                    Text(entry.body).font(.caption).lineLimit(2).foregroundStyle(.primary)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(6)
            }
            .frame(maxWidth: .infinity)
        }
    }

    /// Seamless Sunday afternoon flow to move unfinished work and add new priorities
    /// directly into Monday–Friday of the upcoming week without leaving Weekly Review.
    private var planNextWeekSection: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Label("Plan Next Week", systemImage: "calendar.badge.plus")
                            .font(.headline)
                        Text("Move unfinished tasks or add new priorities directly into \(store.calendar.isoWeek(of: nextWeekMonday).label) (Mon–Fri).")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }

                if !remainingCommitments.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Remaining Commitments from This Week (\(remainingCommitments.count))")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        ForEach(remainingCommitments) { task in
                            HStack(spacing: 8) {
                                Text(task.title)
                                    .font(.callout)
                                    .lineLimit(1)
                                Spacer()
                                ForEach(Array(nextWeekDays.enumerated()), id: \.offset) { idx, targetDay in
                                    Button(["Mon", "Tue", "Wed", "Thu", "Fri"][idx]) {
                                        var moved = task
                                        moved.plannedDay = targetDay
                                        Task { try? await store.saveTask(moved, actionOverride: "planned_next_week") }
                                    }
                                    .controlSize(.mini)
                                }
                                Button("Backlog") {
                                    var moved = task
                                    moved.plannedDay = nil
                                    moved.startMinutes = nil
                                    moved.endMinutes = nil
                                    Task { try? await store.saveTask(moved) }
                                }
                                .controlSize(.mini)
                            }
                            .padding(.vertical, 2)
                        }
                    }
                    Divider()
                }

                HStack(spacing: 8) {
                    TextField("Add a priority for next week…", text: $planNextWeekNewTitle)
                        .textFieldStyle(.roundedBorder)
                    Picker("Day", selection: $planNextWeekDayIndex) {
                        ForEach(Array(nextWeekDays.enumerated()), id: \.offset) { idx, day in
                            Text(store.calendar.formatDisplay(day, style: .shortWeekday)).tag(idx)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 110)

                    Picker("Goal", selection: $planNextWeekGoalID) {
                        Text("No goal").tag(UUID?.none)
                        ForEach(store.goals.filter { !$0.isArchived && $0.state == .active }) { g in
                            Text(g.title).tag(UUID?.some(g.id))
                        }
                    }
                    .labelsHidden()
                    .frame(width: 160)

                    Button("Add Priority") {
                        let title = planNextWeekNewTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !title.isEmpty else { return }
                        let targetDay = nextWeekDays[max(0, min(4, planNextWeekDayIndex))]
                        let now = store.clock.now
                        let newTask = TaskItem(
                            id: UUID(), goalID: planNextWeekGoalID,
                            title: title, details: "",
                            dueDay: nil, plannedDay: targetDay,
                            startMinutes: nil, endMinutes: nil,
                            state: .open, completedAt: nil, isPriority: true,
                            recurrenceID: nil, originalOccurrenceDay: nil, isSkipped: false,
                            sortOrder: 0, createdAt: now, updatedAt: now
                        )
                        planNextWeekNewTitle = ""
                        Task { try? await store.saveTask(newTask) }
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .padding(8)
        }
    }
}

private struct ReviewReflectionField: View {
    @Environment(AppStore.self) private var store
    let day: LocalDay
    let type: EntryType
    let prompt: String
    @State private var localText = ""
    @State private var loadedKey: DraftKey?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(prompt)
                .font(.subheadline.weight(.semibold))
            TextEditor(text: $localText)
                .font(.body)
                .frame(minHeight: 110)
                .padding(6)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.22), lineWidth: 1))
                .onChange(of: localText) { _, newValue in
                    guard loadedKey == DraftKey(day: day, type: type) else { return }
                    let current = store.draft(for: day, type: type)
                    if newValue != current.body {
                        store.updateDraft(day: day, type: type, body: newValue, goalIDs: current.goalIDs)
                    }
                }
        }
        .onAppear { sync() }
        .onChange(of: day) { _, _ in sync() }
        .onChange(of: type) { _, _ in sync() }
    }

    private func sync() {
        let key = DraftKey(day: day, type: type)
        loadedKey = nil
        localText = store.draft(for: day, type: type).body
        loadedKey = key
    }
}
