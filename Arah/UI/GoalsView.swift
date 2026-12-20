import SwiftUI

struct GoalsView: View {
    @Environment(AppStore.self) private var store
    @State private var showArchived = false
    @State private var directTimelineOnly = false
    @State private var confirmCompleteGoal: Goal?
    @State private var openDescendantsWarningCount = 0

    private var visibleGoals: [Goal] {
        store.goals.filter { showArchived ? true : !$0.isArchived }
    }

    private var rootGoals: [Goal] {
        visibleGoals.filter { g in
            guard let pid = g.parentID else { return true }
            return !visibleGoals.contains(where: { $0.id == pid })
        }
    }

    private var selectedGoal: Goal? {
        store.goals.first { $0.id == store.selectedGoalID }
    }

    var body: some View {
        HSplitView {
            outlinePane
                .frame(minWidth: 260, idealWidth: 300, maxWidth: 420)
            detailPane
                .frame(minWidth: 380)
        }
        .alert("Complete Goal With Open Items?", isPresented: Binding(
            get: { confirmCompleteGoal != nil },
            set: { if !$0 { confirmCompleteGoal = nil } }
        )) {
            Button("Cancel", role: .cancel) { confirmCompleteGoal = nil }
            Button("Mark Goal Complete Only") {
                if var g = confirmCompleteGoal {
                    g.state = .completed
                    confirmCompleteGoal = nil
                    Task { try? await store.saveGoal(g) }
                }
            }
        } message: {
            Text("This goal still has \(openDescendantsWarningCount) open child goal(s) or task(s). Marking this goal complete will NOT silently complete its children.")
        }
    }

    private var outlinePane: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Goals")
                    .font(.headline)
                Spacer()
                Toggle("Archived", isOn: $showArchived)
                    .toggleStyle(.checkbox)
                    .font(.caption)
                Button {
                    store.newGoalParentID = nil
                    store.newGoalLevel = .year
                    store.showNewGoalSheet = true
                } label: {
                    Image(systemName: "plus")
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Add root goal")
            }
            .padding(12)
            Divider()

            if rootGoals.isEmpty {
                VStack(spacing: 10) {
                    Text("No goals yet")
                        .font(.subheadline.weight(.medium))
                    Text("Add a Vision or Annual goal to connect your daily coffee reflections to long-term direction.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Button("Add Annual Goal") {
                        store.newGoalParentID = nil
                        store.newGoalLevel = .year
                        store.showNewGoalSheet = true
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(selection: Bindable(store).selectedGoalID) {
                    ForEach(rootGoals) { goal in
                        GoalTreeRow(goal: goal, allVisible: visibleGoals, depth: 0)
                    }
                }
                .listStyle(.inset)
            }
        }
    }

    @ViewBuilder
    private var detailPane: some View {
        if let goal = selectedGoal {
            goalDetail(goal)
        } else {
            ContentUnavailableView(
                "Select a Goal",
                systemImage: "target",
                description: Text("Inspect its purpose, progress, linked files, tasks, and full timeline.")
            )
        }
    }

    private func goalDetail(_ goal: Goal) -> some View {
        let snap = store.progressSnapshots[goal.id]
        let path = GoalHierarchy.pathString(of: goal.id, in: store.goals, includeSelf: false)
        let children = store.goals.filter { $0.parentID == goal.id && (showArchived || !$0.isArchived) }
        let directTasks = store.tasks.filter { $0.goalID == goal.id && !$0.isSkipped }
        let timelineEntries = buildTimeline(for: goal)

        return ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                // Header
                VStack(alignment: .leading, spacing: 6) {
                    if !path.isEmpty {
                        Text(path)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(goal.title)
                            .font(.title2.weight(.semibold))
                        if goal.isArchived {
                            StatusPill(text: "Archived", color: .secondary)
                        } else if goal.state == .paused {
                            StatusPill(text: "Paused", color: .orange)
                        } else if goal.state == .completed {
                            StatusPill(text: "Completed", color: .teal)
                        }
                        if snap?.needsAttention == true {
                            StatusPill(text: "Needs attention", color: .orange)
                        }
                    }

                    HStack(spacing: 12) {
                        Text("\(goal.level.displayName) · \(goal.periodLabel)")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Text("Progress: \(snap?.displayText ?? "0%")")
                            .font(.subheadline.monospacedDigit().weight(.medium))
                            .foregroundStyle(.teal)
                        if goal.progressMode == .manualValue {
                            Text("(\(formatNumber(goal.manualCurrent)) / \(formatNumber(goal.manualTarget)))")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                // Actions toolbar
                HStack(spacing: 8) {
                    if !goal.level.allowedChildLevels.isEmpty {
                        Button("Add Child") {
                            store.newGoalParentID = goal.id
                            store.newGoalLevel = goal.level.allowedChildLevels.first
                            store.showNewGoalSheet = true
                        }
                    }
                    Button("Edit / Move") {
                        store.editingGoal = goal
                    }
                    Button("New Journal Entry") {
                        store.requestNewNote(goalID: goal.id)
                    }
                    Button("Add Task") {
                        store.requestNewTask(goalID: goal.id)
                    }
                    Spacer()
                    if goal.state == .active && !goal.isArchived {
                        Button("Pause") {
                            var g = goal; g.state = .paused
                            Task { try? await store.saveGoal(g) }
                        }
                        Button("Complete") {
                            let openCount = GoalHierarchy.openDescendantCount(of: goal.id, in: store.goals, tasks: store.tasks)
                            if openCount > 0 {
                                openDescendantsWarningCount = openCount
                                confirmCompleteGoal = goal
                            } else {
                                var g = goal; g.state = .completed
                                Task { try? await store.saveGoal(g) }
                            }
                        }
                        .buttonStyle(.borderedProminent)
                    } else if !goal.isArchived {
                        Button("Reopen") {
                            var g = goal; g.state = .active
                            Task { try? await store.saveGoal(g) }
                        }
                    }
                    Button(goal.isArchived ? "Restore" : "Archive") {
                        var g = goal; g.isArchived.toggle()
                        Task { try? await store.saveGoal(g) }
                    }
                }

                // Why & Definition of Done
                if !goal.purpose.isEmpty || !goal.successCriterion.isEmpty {
                    GroupBox {
                        VStack(alignment: .leading, spacing: 8) {
                            if !goal.purpose.isEmpty {
                                Text("Why this matters").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                Text(goal.purpose).font(.callout)
                            }
                            if !goal.successCriterion.isEmpty {
                                Text("Definition of done").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                Text(goal.successCriterion).font(.callout)
                            }
                        }
                        .padding(6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }

                // Linked Files
                LinkedFilesSection(targetType: .goal, targetID: goal.id)

                // Cross-Year References (Client GSAs, Playbooks, Reference Docs)
                goalLibraryNotesSection(goal)

                // Direct Children
                if !children.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Child Goals").font(.subheadline.weight(.semibold))
                        ForEach(children) { child in
                            Button {
                                store.selectedGoalID = child.id
                            } label: {
                                HStack {
                                    Text("\(child.level.displayName) · \(child.title)")
                                        .font(.callout)
                                    Spacer()
                                    Text(store.progressSnapshots[child.id]?.displayText ?? "")
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                                .padding(8)
                                .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                // Direct Tasks
                VStack(alignment: .leading, spacing: 6) {
                    Text("Tasks (\(directTasks.count))").font(.subheadline.weight(.semibold))
                    if directTasks.isEmpty {
                        Text("No direct tasks linked to this goal.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(directTasks) { task in
                            HStack(spacing: 8) {
                                Button {
                                    Task { await store.toggleTaskCompletion(task) }
                                } label: {
                                    Image(systemName: task.state == .done ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(task.state == .done ? .teal : .secondary)
                                }
                                .buttonStyle(.plain)
                                Text(task.title)
                                    .font(.callout)
                                    .strikethrough(task.state == .done)
                                if SchedulingLogic.isOutOfGoalPeriod(task: task, goal: goal) {
                                    StatusPill(text: "Outside period", color: .orange)
                                }
                                Spacer()
                                if let p = task.plannedDay {
                                    Text(p.stringValue)
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .contentShape(Rectangle())
                            .onTapGesture { store.editingTask = task }
                        }
                    }
                }

                // Deduplicated Combined Timeline
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Timeline (\(timelineEntries.count))")
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        Toggle("Direct only", isOn: $directTimelineOnly)
                            .toggleStyle(.checkbox)
                            .font(.caption)
                    }
                    if timelineEntries.isEmpty {
                        Text("No journal entries or notes linked yet.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(timelineEntries) { entry in
                            Button {
                                store.openJournalEntry(entry.id)
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Label(entry.type.displayName, systemImage: entry.type.systemImage)
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(.teal)
                                        Spacer()
                                        Text("\(entry.localDay.stringValue) · \(store.calendar.formatInstantShort(entry.updatedAt))")
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }
                                    Text(entry.body)
                                        .font(.callout)
                                        .foregroundStyle(.primary)
                                        .lineLimit(3)
                                        .multilineTextAlignment(.leading)
                                }
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(24)
        }
    }

    private func goalLibraryNotesSection(_ goal: Goal) -> some View {
        let familyIDs = GoalHierarchy.descendantIDs(of: goal.id, in: store.goals).union([goal.id])
        let linked = store.libraryNotes.filter { note in
            note.goalIDs.contains(where: { familyIDs.contains($0) })
        }
        let unlinked = store.libraryNotes.filter { note in
            !note.goalIDs.contains(goal.id)
        }

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("References (All Years)", systemImage: "books.vertical")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                if !unlinked.isEmpty {
                    Menu {
                        ForEach(unlinked) { note in
                            Button {
                                Task { await store.setReferenceGoal(noteID: note.id, goalID: goal.id, linked: true) }
                            } label: {
                                Text("\(note.category): \(note.title)")
                            }
                            .disabled(store.savingLibraryIDs.contains(note.id))
                        }
                    } label: {
                        Label("Link Existing", systemImage: "link")
                    }
                    .controlSize(.small)
                }
                Button {
                    store.requestNewLibraryNote(goalID: goal.id)
                } label: {
                    Label("New Reference", systemImage: "plus")
                }
                .controlSize(.small)
            }

            if linked.isEmpty {
                Text("Link reusable reference notes (like client GSAs, contracts, or playbooks) so they stay accessible from goals every year.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(linked) { note in
                    HStack {
                        Button {
                            store.openLibraryNote(note.id)
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: note.isPinned ? "pin.fill" : "doc.text")
                                    .foregroundStyle(.teal)
                                    .font(.caption)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(note.title)
                                        .font(.callout.weight(.medium))
                                        .foregroundStyle(.primary)
                                    Text(note.category)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        .buttonStyle(.plain)

                        if note.goalIDs.contains(goal.id) {
                            Button {
                                Task { await store.setReferenceGoal(noteID: note.id, goalID: goal.id, linked: false) }
                            } label: {
                                Image(systemName: "xmark.circle")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .disabled(store.savingLibraryIDs.contains(note.id))
                            .help("Unlink from this goal (keeps note in Knowledge Base)")
                        }
                    }
                    .padding(8)
                    .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
                }
            }
        }
    }

    private func buildTimeline(for goal: Goal) -> [Entry] {
        let family: Set<UUID>
        if directTimelineOnly {
            family = [goal.id]
        } else {
            family = GoalHierarchy.descendantIDs(of: goal.id, in: store.goals).union([goal.id])
        }
        var seen = Set<UUID>()
        return store.entries.filter { entry in
            entry.goalIDs.contains(where: { family.contains($0) }) && seen.insert(entry.id).inserted
        }
    }

    private func formatNumber(_ value: Double) -> String {
        value.rounded() == value ? "\(Int(value))" : String(format: "%.1f", value)
    }
}

private struct GoalTreeRow: View {
    @Environment(AppStore.self) private var store
    let goal: Goal
    let allVisible: [Goal]
    let depth: Int

    private var children: [Goal] {
        allVisible.filter { $0.parentID == goal.id }
    }

    var body: some View {
        let snap = store.progressSnapshots[goal.id]
        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(goal.title)
                        .font(.callout.weight(depth == 0 ? .semibold : .regular))
                        .foregroundStyle(goal.isArchived ? .secondary : .primary)
                        .lineLimit(1)
                    if snap?.needsAttention == true {
                        Circle()
                            .fill(Color.orange)
                            .frame(width: 6, height: 6)
                            .accessibilityLabel("Needs attention")
                    }
                }
                Text("\(goal.level.displayName) · \(goal.periodLabel) · \(goal.state.displayName)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text(snap?.displayText ?? "")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.leading, CGFloat(depth * 14))
        .tag(goal.id)

        ForEach(children) { child in
            GoalTreeRow(goal: child, allVisible: allVisible, depth: depth + 1)
        }
    }
}
