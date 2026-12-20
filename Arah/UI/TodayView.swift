import SwiftUI

struct TodayView: View {
    @Environment(AppStore.self) private var store
    @State private var carryoverPickTask: TaskItem?
    @State private var carryoverPickedDate = Date()

    private var day: LocalDay { store.selectedDay }
    private var yesterday: LocalDay { store.calendar.addingDays(-1, to: day) }

    private var activeWeekGoals: [Goal] {
        let range = store.calendar.weekRange(containing: day)
        return store.goals.filter { g in
            !g.isArchived && g.level == .week && g.state == .active &&
            (g.dateRange?.overlaps(range) ?? true)
        }
    }

    private var yesterdayCompleted: [TaskItem] {
        store.tasks.filter {
            $0.state == .done && !$0.isSkipped &&
            $0.completedAt.map { store.calendar.localDay(from: $0) } == yesterday
        }
    }

    private var carryover: [TaskItem] {
        day == store.todayDay ? SchedulingLogic.carryoverTasks(before: day, tasks: store.tasks) : []
    }

    private var todayTasks: [TaskItem] {
        store.tasks.filter { $0.plannedDay == day && !$0.isSkipped && $0.state != .canceled }
    }

    private var highlightedPriorities: [TaskItem] {
        Array(todayTasks.filter { $0.isPriority }.prefix(3))
    }

    private var timedTasks: [TaskItem] {
        todayTasks.filter(\.isTimed).sorted { ($0.startMinutes ?? 0) < ($1.startMinutes ?? 0) }
    }

    private var unfinishedToday: [TaskItem] {
        todayTasks.filter { $0.state == .open }
    }

    private var isBlankVault: Bool {
        store.goals.isEmpty && store.tasks.isEmpty && store.entries.isEmpty
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                headerBar

                if store.activeBackupReminderNeeded {
                    backupReminderBanner
                }

                if isBlankVault {
                    firstLaunchPrompt
                }

                if !activeWeekGoals.isEmpty {
                    weekGoalsSection
                }

                if !carryover.isEmpty {
                    carryoverSection
                }

                morningEntrySection

                prioritiesAndScheduleRow
            }
            .padding(28)
            .frame(maxWidth: 820, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .sheet(item: $carryoverPickTask) { task in
            VStack(alignment: .leading, spacing: 14) {
                Text("Reschedule '\(task.title)'")
                    .font(.headline)
                DatePicker("Planned date", selection: $carryoverPickedDate, displayedComponents: .date)
                HStack {
                    Spacer()
                    Button("Cancel") { carryoverPickTask = nil }
                        .keyboardShortcut(.cancelAction)
                    Button("Move") {
                        let picked = store.calendar.localDay(from: carryoverPickedDate)
                        var updated = task
                        updated.plannedDay = picked
                        carryoverPickTask = nil
                        Task { try? await store.saveTask(updated) }
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .padding(20)
            .frame(width: 340)
        }
    }

    private var headerBar: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(store.calendar.formatDisplay(day, style: .full))
                    .font(.title.weight(.semibold))
                HStack(spacing: 8) {
                    Text(store.calendar.isoWeek(of: day).label)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    if day == store.todayDay {
                        StatusPill(text: "Today", color: .teal)
                    } else {
                        StatusPill(text: "Historical / Planned", color: .secondary)
                    }
                }
            }

            Spacer()

            HStack(spacing: 6) {
                Button {
                    Task {
                        await store.flushAllDrafts()
                        guard !store.hasUnsavedFailedDraft else { return }
                        store.selectedDay = store.calendar.addingDays(-1, to: day)
                    }
                } label: {
                    Image(systemName: "chevron.left")
                }
                .accessibilityLabel("Previous day")

                Button("Today") {
                    Task {
                        await store.flushAllDrafts()
                        guard !store.hasUnsavedFailedDraft else { return }
                        store.selectedDay = store.todayDay
                    }
                }
                .disabled(day == store.todayDay)

                Button {
                    Task {
                        await store.flushAllDrafts()
                        guard !store.hasUnsavedFailedDraft else { return }
                        store.selectedDay = store.calendar.addingDays(1, to: day)
                    }
                } label: {
                    Image(systemName: "chevron.right")
                }
                .accessibilityLabel("Next day")
            }

            SaveStatusBadge(status: store.saveStatus) {
                Task { await store.flushAllDrafts() }
            }
            .padding(.leading, 8)
        }
    }

    private var backupReminderBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "externaldrive.badge.timemachine")
                .foregroundStyle(.teal)
            Text("It has been over 7 days since your last encrypted backup.")
                .font(.callout)
            Spacer()
            Button("Export Backup…") {
                store.showExportBackupSheet = true
            }
            .controlSize(.small)
        }
        .padding(10)
        .background(Color.teal.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
    }

    private var firstLaunchPrompt: some View {
        GroupBox {
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("A quiet slate for your morning")
                        .font(.headline)
                    Text("Start writing right away below, or set your first annual goal when ready.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Add annual goal") {
                    store.newGoalParentID = nil
                    store.newGoalLevel = .year
                    store.showNewGoalSheet = true
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(6)
        }
    }

    private var weekGoalsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("This Week's Active Goals")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            VStack(spacing: 6) {
                ForEach(activeWeekGoals) { goal in
                    let annual = GoalHierarchy.annualAncestor(of: goal.id, in: store.goals)
                    let snap = store.progressSnapshots[goal.id]
                    Button {
                        store.openGoal(goal.id)
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                if let annual {
                                    Text(annual.title)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Text(goal.title)
                                    .font(.callout.weight(.medium))
                                    .foregroundStyle(.primary)
                            }
                            Spacer()
                            if snap?.needsAttention == true {
                                StatusPill(text: "Needs attention", color: .orange)
                            }
                            if let text = snap?.displayText {
                                Text(text)
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            Image(systemName: "chevron.right")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        }
                        .padding(10)
                        .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var carryoverSection: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                Label("Unfinished From Earlier Days (\(carryover.count))", systemImage: "arrow.uturn.right")
                    .font(.subheadline.weight(.semibold))
                ForEach(carryover) { task in
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(task.title)
                                .font(.callout)
                            if let p = task.plannedDay {
                                Text("Planned \(p.stringValue)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Button("Move to today") {
                            var updated = task
                            updated.plannedDay = day
                            Task { try? await store.saveTask(updated) }
                        }
                        .controlSize(.small)
                        Button("Pick date") {
                            carryoverPickedDate = store.calendar.startOfDay(for: day)
                            carryoverPickTask = task
                        }
                        .controlSize(.small)
                        Button("Backlog") {
                            var updated = task
                            updated.plannedDay = nil
                            updated.startMinutes = nil
                            updated.endMinutes = nil
                            Task { try? await store.saveTask(updated) }
                        }
                        .controlSize(.small)
                    }
                }
            }
            .padding(6)
        }
    }

    private var morningEntrySection: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Morning Entry")
                    .font(.title3.weight(.semibold))
                Spacer()
                Button {
                    store.presentVoice(day: day)
                } label: {
                    Label("Voice Reflection", systemImage: "mic")
                }
                .disabled(store.loadingSession)
                .controlSize(.small)
                Button {
                    store.requestNewNote()
                } label: {
                    Label("New Journal Entry", systemImage: "square.and.pencil")
                }
                .controlSize(.small)
            }

            if !yesterdayCompleted.isEmpty {
                GroupBox {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Yesterday's completed tasks (read-only suggestions)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        ForEach(yesterdayCompleted) { task in
                            HStack {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(.teal)
                                    .font(.caption)
                                Text(task.title)
                                    .font(.callout)
                                Spacer()
                                Button("Insert") {
                                    let current = store.draft(for: day, type: .morningAchieved)
                                    let bullet = "• \(task.title)"
                                    let next = current.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                        ? bullet
                                        : "\(current.body)\n\(bullet)"
                                    store.updateDraft(day: day, type: .morningAchieved, body: next, goalIDs: current.goalIDs)
                                }
                                .controlSize(.mini)
                            }
                        }
                    }
                    .padding(4)
                }
            }

            MorningPromptField(
                day: day,
                type: .morningAchieved,
                prompt: "1. What did I achieve yesterday?"
            )
            MorningPromptField(
                day: day,
                type: .morningPriority,
                prompt: "2. What matters most today?"
            )
            MorningPromptField(
                day: day,
                type: .morningBlocker,
                prompt: "3. What is blocking me, or what did I learn?"
            )
        }
    }

    private var prioritiesAndScheduleRow: some View {
        HStack(alignment: .top, spacing: 16) {
            GroupBox {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Today's Priorities")
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        Button {
                            store.requestNewTask(plannedDay: day)
                        } label: {
                            Image(systemName: "plus")
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Add task for today")
                    }

                    if highlightedPriorities.isEmpty && unfinishedToday.isEmpty {
                        Text("No tasks planned for today yet.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(highlightedPriorities) { task in
                            taskRow(task, highlight: true)
                        }
                        let others = unfinishedToday.filter { t in !highlightedPriorities.contains(where: { $0.id == t.id }) }
                        if !others.isEmpty {
                            Divider()
                            ForEach(others) { task in
                                taskRow(task, highlight: false)
                            }
                        }
                    }
                }
                .padding(6)
            }
            .frame(maxWidth: .infinity)

            GroupBox {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Today's Schedule")
                        .font(.subheadline.weight(.semibold))
                    if timedTasks.isEmpty {
                        Text("No time blocks reserved yet. Use Week (⌘2) or press ⌘N to schedule.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(timedTasks) { task in
                            HStack(spacing: 8) {
                                Text(task.timeLabel ?? "")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.teal)
                                    .frame(width: 86, alignment: .leading)
                                Text(task.title)
                                    .font(.callout)
                                    .strikethrough(task.state == .done)
                                    .foregroundStyle(task.state == .done ? .secondary : .primary)
                                Spacer()
                            }
                            .contentShape(Rectangle())
                            .onTapGesture { store.editingTask = task }
                        }
                    }
                }
                .padding(6)
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func taskRow(_ task: TaskItem, highlight: Bool) -> some View {
        HStack(spacing: 8) {
            Button {
                Task { await store.toggleTaskCompletion(task) }
            } label: {
                Image(systemName: task.state == .done ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(task.state == .done ? .teal : (highlight ? .accentColor : .secondary))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(task.state == .done ? "Mark \(task.title) open" : "Complete \(task.title)")

            VStack(alignment: .leading, spacing: 1) {
                Text(task.title)
                    .font(.callout)
                    .strikethrough(task.state == .done)
                    .foregroundStyle(task.state == .done ? .secondary : .primary)
                if SchedulingLogic.isOverdue(task, today: store.todayDay) {
                    StatusPill(text: "Overdue", color: .red)
                }
            }
            Spacer()
            Button {
                store.editingTask = task
            } label: {
                Image(systemName: "pencil")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
    }
}

private struct MorningPromptField: View {
    @Environment(AppStore.self) private var store
    let day: LocalDay
    let type: EntryType
    let prompt: String

    @State private var localText = ""
    @State private var localGoalIDs: [UUID] = []
    @State private var lastLoadedKey: DraftKey?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(prompt)
                    .font(.subheadline.weight(.medium))
                Spacer()
                if !localText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Button {
                        let firstLine = localText
                            .split(whereSeparator: \.isNewline)
                            .map(String.init)
                            .first ?? localText
                        store.requestNewTask(
                            title: String(firstLine.prefix(120)),
                            goalID: localGoalIDs.first,
                            plannedDay: day
                        )
                    } label: {
                        Label("Create task", systemImage: "plus.square.on.square")
                            .font(.caption)
                    }
                    .buttonStyle(.borderless)
                }
            }

            TextEditor(text: $localText)
                .font(.body)
                .frame(minHeight: 82)
                .padding(6)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(Color.secondary.opacity(0.22), lineWidth: 1)
                )
                .accessibilityLabel(prompt)
                .onChange(of: localText) { _, newValue in
                    guard lastLoadedKey == DraftKey(day: day, type: type) else { return }
                    let current = store.draft(for: day, type: type)
                    if newValue != current.body {
                        store.updateDraft(day: day, type: type, body: newValue, goalIDs: localGoalIDs)
                    }
                }

            GoalChipBar(selectedIDs: localGoalIDs, allGoals: store.goals) { toggledID in
                if let idx = localGoalIDs.firstIndex(of: toggledID) {
                    localGoalIDs.remove(at: idx)
                } else {
                    localGoalIDs.append(toggledID)
                }
                store.updateDraft(day: day, type: type, body: localText, goalIDs: localGoalIDs)
            }
        }
        .onAppear { syncFromStore() }
        .onChange(of: day) { _, _ in syncFromStore() }
        .onChange(of: store.draft(for: day, type: type).body) { _, incoming in
            if incoming != localText {
                localText = incoming
            }
        }
    }

    private func syncFromStore() {
        let key = DraftKey(day: day, type: type)
        let d = store.draft(for: day, type: type)
        lastLoadedKey = nil
        localText = d.body
        localGoalIDs = d.goalIDs
        lastLoadedKey = key
    }
}
