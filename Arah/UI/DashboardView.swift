import SwiftUI

struct DashboardView: View {
    @Environment(AppStore.self) private var store

    private var activeGoals: [Goal] {
        store.goals.filter { !$0.isArchived && $0.state == .active }
            .sorted { ($0.level.rank, $0.periodStart ?? LocalDay(year: 9999, month: 1, day: 1)) < ($1.level.rank, $1.periodStart ?? LocalDay(year: 9999, month: 1, day: 1)) }
    }

    private var openTasksCount: Int {
        store.tasks.filter { $0.state == .open && !$0.isSkipped }.count
    }

    private var overdueCount: Int {
        store.tasks.filter { SchedulingLogic.isOverdue($0, today: store.todayDay) }.count
    }

    private var urgentTasks: [TaskItem] {
        store.urgentTasks
    }

    private var todayTimedTasks: [TaskItem] {
        store.tasks.filter {
            $0.plannedDay == store.todayDay && $0.isTimed && !$0.isSkipped && $0.state != .canceled
        }
        .sorted { ($0.startMinutes ?? 0) < ($1.startMinutes ?? 0) }
    }

    private var recentLibraryNotes: [LibraryNote] {
        Array(store.libraryNotes.prefix(5))
    }

    private var greeting: String {
        let mins = store.calendar.localMinutesOfDay(from: store.clock.now)
        let hour = mins / 60
        if hour < 12 { return "Good morning" }
        if hour < 17 { return "Good afternoon" }
        return "Good evening"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                headerBar

                if store.activeBackupReminderNeeded {
                    backupBanner
                }

                summaryTilesRow

                // Main 2-column grid: Urgent Tasks (Top 5) + Active Goals
                HStack(alignment: .top, spacing: 16) {
                    urgentTasksTile
                        .frame(maxWidth: .infinity)
                    activeGoalsTile
                        .frame(maxWidth: .infinity)
                }

                // Bottom 2-column grid: Library Notes + Today's Schedule
                HStack(alignment: .top, spacing: 16) {
                    libraryTile
                        .frame(maxWidth: .infinity)
                    todayScheduleTile
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(28)
            .frame(maxWidth: 980, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
        }
    }

    private var headerBar: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 3) {
                Text(greeting)
                    .font(.largeTitle.weight(.semibold))
                Text("\(store.calendar.formatDisplay(store.todayDay, style: .full)) · \(store.calendar.isoWeek(of: store.todayDay).label)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            HStack(spacing: 8) {
                Button {
                    store.selectedDay = store.todayDay
                    store.selectedSection = .today
                } label: {
                    Label("Write Today", systemImage: "sun.horizon")
                }
                .buttonStyle(.borderedProminent)

                Button {
                    store.requestNewTask(plannedDay: store.todayDay)
                } label: {
                    Label("New Task", systemImage: "plus")
                }

                Button {
                    store.requestNewLibraryNote()
                } label: {
                    Label("Library Note", systemImage: "books.vertical")
                }
            }
        }
    }

    private var backupBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "externaldrive.badge.timemachine")
                .foregroundStyle(.teal)
            Text("More than 7 days since your last encrypted backup.")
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

    private var summaryTilesRow: some View {
        HStack(spacing: 12) {
            statTile(
                title: "Active Goals",
                value: "\(activeGoals.count)",
                subtitle: "Across all horizons",
                icon: "target",
                accent: .teal
            ) {
                store.selectedSection = .goals
            }

            statTile(
                title: "Open Tasks",
                value: "\(openTasksCount)",
                subtitle: urgentTasks.isEmpty ? "All caught up" : "\(urgentTasks.count) near target",
                icon: "checklist",
                accent: .teal
            ) {
                store.selectedSection = .week
            }

            statTile(
                title: "Overdue",
                value: "\(overdueCount)",
                subtitle: overdueCount == 0 ? "None overdue" : "Needs action",
                icon: "exclamationmark.circle",
                accent: overdueCount > 0 ? .red : .secondary
            ) {
                store.selectedSection = .today
            }

            statTile(
                title: "Library Notes",
                value: "\(store.libraryNotes.count)",
                subtitle: "Reusable across years",
                icon: "books.vertical",
                accent: .teal
            ) {
                store.selectedSection = .library
            }
        }
    }

    private func statTile(
        title: String,
        value: String,
        subtitle: String,
        icon: String,
        accent: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(title)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Image(systemName: icon)
                        .font(.caption)
                        .foregroundStyle(accent)
                }
                Text(value)
                    .font(.system(size: 28, weight: .semibold).monospacedDigit())
                    .foregroundStyle(accent == .red && value != "0" ? .red : .primary)
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(Color.secondary.opacity(0.12), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    /// Top 5 urgent open tasks nearest their due date / target.
    private var urgentTasksTile: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("Urgent Tasks (Top 5 Near Target)", systemImage: "flame")
                        .font(.headline)
                        .foregroundStyle(overdueCount > 0 ? .orange : .primary)
                    Spacer()
                    Button("See All") {
                        store.selectedSection = .week
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                }

                if urgentTasks.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("No urgent tasks near target.")
                            .font(.callout.weight(.medium))
                        Text("Tasks with due dates, overdue items, or near-term priorities appear here automatically.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 16)
                } else {
                    VStack(spacing: 8) {
                        ForEach(Array(urgentTasks.enumerated()), id: \.element.id) { index, task in
                            urgentTaskRow(task, rank: index + 1)
                        }
                    }
                }
            }
            .padding(8)
        }
    }

    private func urgentTaskRow(_ task: TaskItem, rank: Int) -> some View {
        let isOverdue = SchedulingLogic.isOverdue(task, today: store.todayDay)
        let goalTitle = task.goalID.flatMap { gid in store.goals.first(where: { $0.id == gid })?.title }

        return HStack(spacing: 10) {
            Button {
                Task { await store.toggleTaskCompletion(task) }
            } label: {
                Image(systemName: "circle")
                    .font(.body)
                    .foregroundStyle(isOverdue ? .red : .teal)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Complete \(task.title)")

            VStack(alignment: .leading, spacing: 2) {
                Text(task.title)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                HStack(spacing: 6) {
                    if let goalTitle {
                        Text(goalTitle)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }

            Spacer()

            targetCountdownPill(for: task, isOverdue: isOverdue)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            (isOverdue ? Color.red.opacity(0.07) : Color.secondary.opacity(0.06)),
            in: RoundedRectangle(cornerRadius: 8)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            store.editingTask = task
        }
    }

    private func targetCountdownPill(for task: TaskItem, isOverdue: Bool) -> some View {
        if let due = task.dueDay {
            let diff = store.calendar.daysBetween(store.todayDay, and: due)
            if diff < 0 {
                return StatusPill(text: "\(-diff)d overdue", color: .red)
            } else if diff == 0 {
                return StatusPill(text: "Due today", color: .orange)
            } else if diff == 1 {
                return StatusPill(text: "Due tomorrow", color: .orange)
            } else {
                return StatusPill(text: "In \(diff)d", color: .teal)
            }
        } else if task.isPriority {
            return StatusPill(text: "Priority", color: .teal)
        } else if let planned = task.plannedDay {
            return StatusPill(text: planned.stringValue, color: .secondary)
        } else {
            return StatusPill(text: "Open", color: .secondary)
        }
    }

    private var activeGoalsTile: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("Active Goals", systemImage: "target")
                        .font(.headline)
                    Spacer()
                    Button("Add Annual") {
                        store.newGoalParentID = nil
                        store.newGoalLevel = .year
                        store.showNewGoalSheet = true
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                }

                if activeGoals.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("No active goals yet.")
                            .font(.callout.weight(.medium))
                        Text("Set a Vision or Annual goal to connect daily work to long-term direction.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 16)
                } else {
                    VStack(spacing: 10) {
                        ForEach(Array(activeGoals.prefix(5))) { goal in
                            let snap = store.progressSnapshots[goal.id]
                            let pct = (snap?.effectivePercent ?? 0) / 100.0
                            Button {
                                store.openGoal(goal.id)
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Text(goal.title)
                                            .font(.callout.weight(.medium))
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                        if snap?.needsAttention == true {
                                            StatusPill(text: "Needs attention", color: .orange)
                                        }
                                        Spacer()
                                        Text(snap?.displayText ?? "0%")
                                            .font(.caption.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }
                                    HStack(spacing: 8) {
                                        Text("\(goal.level.displayName) · \(goal.periodLabel)")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                        Spacer()
                                        ProgressView(value: min(1, max(0, pct)))
                                            .tint(.teal)
                                            .frame(width: 90)
                                    }
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(8)
        }
    }

    private var libraryTile: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("Library Notes (All Years)", systemImage: "books.vertical")
                        .font(.headline)
                    Spacer()
                    Button("Open Library") {
                        store.selectedSection = .library
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                }

                if recentLibraryNotes.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("No reference notes yet.")
                            .font(.callout.weight(.medium))
                        Text("Store client GSAs, playbooks, pricing notes, and key docs accessible from any year's goals.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 12)
                } else {
                    VStack(spacing: 6) {
                        ForEach(recentLibraryNotes) { note in
                            Button {
                                store.openLibraryNote(note.id)
                            } label: {
                                HStack {
                                    if note.isPinned {
                                        Image(systemName: "pin.fill")
                                            .font(.caption2)
                                            .foregroundStyle(.teal)
                                    }
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(note.title)
                                            .font(.callout.weight(.medium))
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                        Text(note.category)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if !note.goalIDs.isEmpty {
                                        StatusPill(text: "\(note.goalIDs.count) goal\(note.goalIDs.count == 1 ? "" : "s")", color: .teal)
                                    }
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(8)
        }
    }

    private var todayScheduleTile: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("Today's Schedule", systemImage: "clock")
                        .font(.headline)
                    Spacer()
                    Button("Open Week") {
                        store.selectedSection = .week
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                }

                if todayTimedTasks.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("No time blocks reserved today.")
                            .font(.callout.weight(.medium))
                        Text("Reserve focused blocks in Week (⌘2) or press ⌘N to schedule.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 12)
                } else {
                    VStack(spacing: 6) {
                        ForEach(todayTimedTasks) { task in
                            HStack(spacing: 8) {
                                Text(task.timeLabel ?? "")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.teal)
                                    .frame(width: 88, alignment: .leading)
                                Text(task.title)
                                    .font(.callout)
                                    .strikethrough(task.state == .done)
                                    .foregroundStyle(task.state == .done ? .secondary : .primary)
                                Spacer()
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                            .contentShape(Rectangle())
                            .onTapGesture { store.editingTask = task }
                        }
                    }
                }
            }
            .padding(8)
        }
    }
}
