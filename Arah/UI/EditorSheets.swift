import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Task Editor Sheet

struct TaskEditorSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    let existingTask: TaskItem?
    @State private var title = ""
    @State private var details = ""
    @State private var goalID: UUID?
    @State private var isPriority = false
    @State private var hasPlannedDate = true
    @State private var plannedDate = Date()
    @State private var hasDueDate = false
    @State private var dueDate = Date()
    @State private var isTimed = false
    @State private var startHour = 8
    @State private var startMin = 0
    @State private var endHour = 8
    @State private var endMin = 30
    @State private var state: TaskState = .open

    // Recurrence (for new tasks)
    @State private var repeats = false
    @State private var recurrencePattern: RecurrencePattern = .weekdays
    @State private var selectedWeekdays: Set<Int> = [1, 2, 3, 4, 5]
    @State private var editScope: RecurrenceEditScope = .thisOccurrence

    @State private var validationError: String?
    @State private var overlapPendingTask: TaskItem?
    @State private var overlapCount = 0

    private var isRecurringInstance: Bool { existingTask?.recurrenceID != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(existingTask == nil ? "New Task" : "Edit Task")
                .font(.title3.weight(.semibold))

            if let validationError {
                Text(validationError)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            TextField("Task title", text: $title)
                .textFieldStyle(.roundedBorder)

            TextField("Details (optional)", text: $details, axis: .vertical)
                .lineLimit(2...4)
                .textFieldStyle(.roundedBorder)

            HStack {
                Picker("Goal", selection: $goalID) {
                    Text("Standalone (no goal)").tag(UUID?.none)
                    ForEach(store.goals.filter { !$0.isArchived }) { g in
                        Text("\(g.level.displayName): \(g.title)").tag(UUID?.some(g.id))
                    }
                }
                Toggle("Priority", isOn: $isPriority)
                    .toggleStyle(.checkbox)
            }

            if let goalID, let goal = store.goals.first(where: { $0.id == goalID }), hasPlannedDate {
                let probe = TaskItem(
                    id: UUID(), goalID: goalID, title: title, details: details,
                    dueDay: hasDueDate ? store.calendar.localDay(from: dueDate) : nil,
                    plannedDay: store.calendar.localDay(from: plannedDate),
                    startMinutes: nil, endMinutes: nil, state: state, completedAt: nil,
                    isPriority: isPriority, recurrenceID: nil, originalOccurrenceDay: nil,
                    isSkipped: false, sortOrder: 0, createdAt: Date(), updatedAt: Date()
                )
                if SchedulingLogic.isOutOfGoalPeriod(task: probe, goal: goal) {
                    StatusPill(text: "Outside '\(goal.periodLabel)' period", color: .orange)
                }
            }

            HStack(spacing: 16) {
                Toggle("Planned date", isOn: $hasPlannedDate)
                if hasPlannedDate {
                    DatePicker("", selection: $plannedDate, displayedComponents: .date)
                        .labelsHidden()
                }
                Toggle("Due date", isOn: $hasDueDate)
                if hasDueDate {
                    DatePicker("", selection: $dueDate, displayedComponents: .date)
                        .labelsHidden()
                }
            }

            if hasPlannedDate {
                Toggle("Reserve time block (exact minutes)", isOn: $isTimed)
                if isTimed {
                    HStack(spacing: 12) {
                        Text("Start").font(.caption).foregroundStyle(.secondary)
                        Stepper("\(String(format: "%02d", startHour))h", value: $startHour, in: 0...23).frame(width: 90)
                        Stepper("\(String(format: "%02d", startMin))m", value: $startMin, in: 0...59).frame(width: 90)
                        Text("End").font(.caption).foregroundStyle(.secondary)
                        Stepper("\(String(format: "%02d", endHour))h", value: $endHour, in: 0...23).frame(width: 90)
                        Stepper("\(String(format: "%02d", endMin))m", value: $endMin, in: 0...59).frame(width: 90)
                    }
                }
            }

            if existingTask == nil {
                Toggle("Repeat task", isOn: $repeats)
                if repeats {
                    Picker("Pattern", selection: $recurrencePattern) {
                        ForEach(RecurrencePattern.allCases, id: \.self) { p in
                            Text(p.displayName).tag(p)
                        }
                    }
                    .pickerStyle(.segmented)
                    if recurrencePattern == .weekly {
                        HStack(spacing: 6) {
                            ForEach([(1, "M"), (2, "T"), (3, "W"), (4, "T"), (5, "F"), (6, "S"), (7, "S")], id: \.0) { num, lbl in
                                Toggle(lbl, isOn: Binding(
                                    get: { selectedWeekdays.contains(num) },
                                    set: { on in
                                        if on { selectedWeekdays.insert(num) } else { selectedWeekdays.remove(num) }
                                    }
                                ))
                                .toggleStyle(.button)
                                .controlSize(.small)
                            }
                        }
                    }
                }
            } else if isRecurringInstance {
                Picker("Apply changes to", selection: $editScope) {
                    ForEach(RecurrenceEditScope.allCases, id: \.self) { s in
                        Text(s.displayName).tag(s)
                    }
                }
                .pickerStyle(.segmented)
            }

            if let existing = existingTask {
                Picker("Status", selection: $state) {
                    ForEach(TaskState.allCases, id: \.self) { s in
                        Text(s.displayName).tag(s)
                    }
                }
                .pickerStyle(.segmented)
                Divider()
                LinkedFilesSection(targetType: .task, targetID: existing.id)
            }

            HStack {
                if let existing = existingTask, isRecurringInstance {
                    Button("Skip Occurrence", role: .destructive) {
                        Task {
                            await store.skipOccurrence(existing, scope: editScope)
                            dismiss()
                        }
                    }
                }
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save") { save(forceOverlap: false) }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 540)
        .onAppear { populate() }
        .alert("Overlapping Time Block", isPresented: Binding(
            get: { overlapPendingTask != nil },
            set: { if !$0 { overlapPendingTask = nil } }
        )) {
            Button("Cancel", role: .cancel) { overlapPendingTask = nil }
            Button("Schedule anyway") {
                if let task = overlapPendingTask {
                    overlapPendingTask = nil
                    commitTask(task)
                }
            }
        } message: {
            Text("This block overlaps with \(overlapCount) existing scheduled task(s).")
        }
    }

    private func populate() {
        if let t = existingTask {
            title = t.title
            details = t.details
            goalID = t.goalID
            isPriority = t.isPriority
            state = t.state
            hasPlannedDate = (t.plannedDay != nil)
            if let p = t.plannedDay { plannedDate = store.calendar.startOfDay(for: p) }
            hasDueDate = (t.dueDay != nil)
            if let d = t.dueDay { dueDate = store.calendar.startOfDay(for: d) }
            if let s = t.startMinutes, let e = t.endMinutes {
                isTimed = true
                startHour = s / 60; startMin = s % 60
                endHour = e / 60; endMin = e % 60
            }
        } else {
            title = store.preselectedTaskTitle ?? ""
            goalID = store.preselectedTaskGoalID
            if let p = store.preselectedTaskDate {
                hasPlannedDate = true
                plannedDate = store.calendar.startOfDay(for: p)
            } else {
                hasPlannedDate = false
            }
            if let s = store.preselectedTaskStartMinutes {
                isTimed = true
                startHour = s / 60; startMin = s % 60
                let e = min(23 * 60 + 59, s + 30)
                endHour = e / 60; endMin = e % 60
            }
        }
    }

    private func save(forceOverlap: Bool) {
        validationError = nil
        let pDay = hasPlannedDate ? store.calendar.localDay(from: plannedDate) : nil
        let dDay = hasDueDate ? store.calendar.localDay(from: dueDate) : nil
        let sMin: Int? = (hasPlannedDate && isTimed) ? (startHour * 60 + startMin) : nil
        let eMin: Int? = (hasPlannedDate && isTimed) ? (endHour * 60 + endMin) : nil

        do {
            try SchedulingLogic.validateTimes(plannedDay: pDay, startMinutes: sMin, endMinutes: eMin)
        } catch {
            validationError = error.localizedDescription
            return
        }

        if existingTask == nil && repeats {
            let startDay = pDay ?? store.todayDay
            let series = TaskSeries(
                id: UUID(), pattern: recurrencePattern,
                weekdayMask: RecurrenceEngine.weekdayMask(for: selectedWeekdays),
                startDay: startDay, endDay: nil,
                goalID: goalID, title: title, details: details,
                startMinutes: sMin, endMinutes: eMin,
                skippedDays: [], createdAt: store.clock.now, updatedAt: store.clock.now
            )
            Task {
                do {
                    try await store.saveSeries(series)
                    dismiss()
                } catch {
                    validationError = error.localizedDescription
                }
            }
            return
        }

        if let existing = existingTask, isRecurringInstance, editScope == .thisAndFuture {
            Task {
                await store.updateFutureOccurrences(fromTask: existing, newTitle: title, newStartMinutes: sMin, newEndMinutes: eMin, newGoalID: goalID)
                dismiss()
            }
            return
        }

        let now = store.clock.now
        var item = existingTask ?? TaskItem(
            id: UUID(), goalID: goalID, title: title, details: details,
            dueDay: dDay, plannedDay: pDay, startMinutes: sMin, endMinutes: eMin,
            state: state, completedAt: nil, isPriority: isPriority,
            recurrenceID: nil, originalOccurrenceDay: nil, isSkipped: false,
            sortOrder: 0, createdAt: now, updatedAt: now
        )
        item.goalID = goalID
        item.title = title
        item.details = details
        item.dueDay = dDay
        item.plannedDay = pDay
        item.startMinutes = sMin
        item.endMinutes = eMin
        item.state = state
        item.isPriority = isPriority

        if !forceOverlap, let pDay, let sMin, let eMin {
            let overlaps = SchedulingLogic.overlappingTasks(for: pDay, startMinutes: sMin, endMinutes: eMin, excludingTaskID: item.id, in: store.tasks)
            if !overlaps.isEmpty {
                overlapPendingTask = item
                overlapCount = overlaps.count
                return
            }
        }
        commitTask(item)
    }

    private func commitTask(_ item: TaskItem) {
        Task {
            do {
                try await store.saveTask(item)
                store.preselectedTaskTitle = nil
                store.preselectedTaskGoalID = nil
                store.preselectedTaskStartMinutes = nil
                dismiss()
            } catch {
                validationError = error.localizedDescription
            }
        }
    }
}

// MARK: - Goal Editor Sheet

struct GoalEditorSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    let existingGoal: Goal?
    @State private var title = ""
    @State private var purpose = ""
    @State private var successCriterion = ""
    @State private var level: GoalLevel = .year
    @State private var parentID: UUID?
    @State private var hasPeriod = true
    @State private var periodStart = Date()
    @State private var periodEnd = Date()
    @State private var progressMode: ProgressMode = .manualPercent
    @State private var manualPercent = 0.0
    @State private var manualCurrent = 0.0
    @State private var manualTarget = 4.0
    @State private var validationError: String?

    private var candidateParents: [Goal] {
        let excluded = existingGoal.map { GoalHierarchy.descendantIDs(of: $0.id, in: store.goals).union([$0.id]) } ?? []
        return store.goals.filter { !$0.isArchived && !excluded.contains($0.id) && $0.level.rank < level.rank }
    }

    private var movePreviewPath: String {
        guard let existing = existingGoal, existing.parentID != parentID else { return "" }
        guard let pid = parentID else { return title }
        let p = GoalHierarchy.pathString(of: pid, in: store.goals)
        return p.isEmpty ? title : "\(p) › \(title)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(existingGoal == nil ? "New Goal" : "Edit / Move Goal")
                .font(.title3.weight(.semibold))

            if let validationError {
                Text(validationError).font(.caption).foregroundStyle(.red)
            }

            TextField("Goal title", text: $title).textFieldStyle(.roundedBorder)
            TextField("Why does this matter?", text: $purpose, axis: .vertical).lineLimit(2...3).textFieldStyle(.roundedBorder)
            TextField("Measurable definition of done", text: $successCriterion).textFieldStyle(.roundedBorder)

            HStack {
                Picker("Level", selection: $level) {
                    ForEach(GoalLevel.allCases, id: \.self) { l in
                        Text(l.displayName).tag(l)
                    }
                }
                .onChange(of: level) { _, newLevel in
                    if newLevel == .vision {
                        hasPeriod = false
                    } else if existingGoal == nil {
                        hasPeriod = true
                        let derived = store.calendar.derivedPeriod(for: newLevel, around: store.selectedDay)
                        if let s = derived.start, let e = derived.end {
                            periodStart = store.calendar.startOfDay(for: s)
                            periodEnd = store.calendar.startOfDay(for: e)
                        }
                    }
                }

                Picker("Parent", selection: $parentID) {
                    Text("None (root)").tag(UUID?.none)
                    ForEach(candidateParents) { p in
                        Text("\(p.level.displayName): \(p.title)").tag(UUID?.some(p.id))
                    }
                }
            }

            if !movePreviewPath.isEmpty {
                Text("New path: \(movePreviewPath)")
                    .font(.caption)
                    .foregroundStyle(.teal)
            }

            if level != .vision {
                HStack {
                    Toggle("Period", isOn: $hasPeriod)
                    if hasPeriod {
                        DatePicker("Start", selection: $periodStart, displayedComponents: .date).labelsHidden()
                        Text("to")
                        DatePicker("End", selection: $periodEnd, displayedComponents: .date).labelsHidden()
                    }
                }
            }

            Picker("Progress mode", selection: $progressMode) {
                ForEach(ProgressMode.allCases, id: \.self) { m in
                    Text(m.displayName).tag(m)
                }
            }
            .pickerStyle(.segmented)

            if progressMode == .manualPercent {
                HStack {
                    Slider(value: $manualPercent, in: 0...100, step: 1)
                    Text("\(Int(manualPercent))%").font(.callout.monospacedDigit()).frame(width: 44)
                }
            } else if progressMode == .manualValue {
                HStack {
                    Text("Current")
                    TextField("Current", value: $manualCurrent, format: .number).textFieldStyle(.roundedBorder).frame(width: 80)
                    Text("Target")
                    TextField("Target", value: $manualTarget, format: .number).textFieldStyle(.roundedBorder).frame(width: 80)
                }
            } else {
                Text("Calculated as the equal-weight mean of direct unarchived child goals (including paused) and direct uncanceled tasks.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { save() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 520)
        .onAppear { populate() }
    }

    private func populate() {
        if let g = existingGoal {
            title = g.title
            purpose = g.purpose
            successCriterion = g.successCriterion
            level = g.level
            parentID = g.parentID
            hasPeriod = (g.periodStart != nil && g.periodEnd != nil)
            if let s = g.periodStart { periodStart = store.calendar.startOfDay(for: s) }
            if let e = g.periodEnd { periodEnd = store.calendar.startOfDay(for: e) }
            progressMode = g.progressMode
            manualPercent = g.manualPercent
            manualCurrent = g.manualCurrent
            manualTarget = g.manualTarget
        } else {
            level = store.newGoalLevel ?? .year
            parentID = store.newGoalParentID
            hasPeriod = (level != .vision)
            let derived = store.calendar.derivedPeriod(for: level, around: store.selectedDay)
            if let s = derived.start, let e = derived.end {
                periodStart = store.calendar.startOfDay(for: s)
                periodEnd = store.calendar.startOfDay(for: e)
            }
        }
    }

    private func save() {
        let now = store.clock.now
        let start = (level != .vision && hasPeriod) ? store.calendar.localDay(from: periodStart) : nil
        let end = (level != .vision && hasPeriod) ? store.calendar.localDay(from: periodEnd) : nil
        var g = existingGoal ?? Goal(
            id: UUID(), parentID: parentID, level: level,
            periodStart: start, periodEnd: end,
            title: title, purpose: purpose, successCriterion: successCriterion,
            state: .active, progressMode: progressMode,
            manualPercent: manualPercent, manualCurrent: manualCurrent, manualTarget: manualTarget,
            sortOrder: 0, isArchived: false, createdAt: now, updatedAt: now
        )
        g.title = title
        g.purpose = purpose
        g.successCriterion = successCriterion
        g.level = level
        g.parentID = parentID
        g.periodStart = start
        g.periodEnd = end
        g.progressMode = progressMode
        g.manualPercent = manualPercent
        g.manualCurrent = manualCurrent
        g.manualTarget = manualTarget

        Task {
            do {
                try await store.saveGoal(g)
                store.selectedGoalID = g.id
                store.newGoalParentID = nil
                store.newGoalLevel = nil
                dismiss()
            } catch {
                validationError = error.localizedDescription
            }
        }
    }
}

// MARK: - New Note Sheet (⇧⌘N)

struct NewNoteSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var type: EntryType = .observation
    @State private var bodyText = ""
    @State private var goalIDs: [UUID] = []
    @State private var dayDate = Date()
    @State private var errorText: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("New Journal Entry").font(.title3.weight(.semibold))
            if let errorText {
                Text(errorText).font(.caption).foregroundStyle(.red)
            }
            HStack {
                Picker("Type", selection: $type) {
                    ForEach(EntryType.freeformTypes, id: \.self) { t in
                        Text(t.displayName).tag(t)
                    }
                }
                .pickerStyle(.segmented)
                DatePicker("", selection: $dayDate, displayedComponents: .date).labelsHidden()
            }

            TextEditor(text: $bodyText)
                .font(.body)
                .frame(minHeight: 150)
                .padding(6)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.22), lineWidth: 1))

            GoalChipBar(selectedIDs: goalIDs, allGoals: store.goals) { id in
                if let idx = goalIDs.firstIndex(of: id) { goalIDs.remove(at: idx) } else { goalIDs.append(id) }
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save Entry") {
                    let trimmed = bodyText.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { return }
                    let now = store.clock.now
                    let entry = Entry(
                        id: UUID(),
                        localDay: store.calendar.localDay(from: dayDate),
                        type: type,
                        body: bodyText,
                        goalIDs: goalIDs,
                        createdAt: now, updatedAt: now
                    )
                    Task {
                        do {
                            try await store.saveFreeformEntry(entry)
                            store.preselectedNoteGoalID = nil
                            dismiss()
                        } catch {
                            errorText = error.localizedDescription
                        }
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(bodyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 500)
        .onAppear {
            dayDate = store.calendar.startOfDay(for: store.selectedDay)
            if let pre = store.preselectedNoteGoalID {
                goalIDs = [pre]
            }
        }
    }
}

// MARK: - Quick Find Sheet (⌘K)

struct QuickFindSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [QuickFindResult] = []
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Find goals, tasks, entries, or linked files…", text: $query)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .focused($isFocused)
                    .onChange(of: query) { _, newValue in
                        Task {
                            results = await store.search(query: newValue)
                        }
                    }
                Button("Esc") { dismiss() }
                    .buttonStyle(.borderless)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(14)
            Divider()

            if results.isEmpty {
                Text(query.isEmpty ? "Start typing to search across your vault." : "No results for '\(query)'.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 160)
            } else {
                List(results) { item in
                    Button {
                        store.openQuickFindResult(item)
                        dismiss()
                    } label: {
                        HStack {
                            StatusPill(text: item.kind.rawValue, color: .teal)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.title).font(.callout).lineLimit(1)
                                Text(item.subtitle).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer()
                        }
                    }
                    .buttonStyle(.plain)
                }
                .frame(minHeight: 200, maxHeight: 340)
            }
        }
        .frame(width: 520)
        .onAppear { isFocused = true }
    }
}

// MARK: - Export Encrypted Backup Sheet

struct ExportBackupSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var pass1 = ""
    @State private var pass2 = ""
    @State private var isExporting = false
    @State private var errorText: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Export Encrypted Backup")
                .font(.title3.weight(.semibold))
            Text("Choose a strong passphrase (at least 12 characters — several random words work well). It is independent of your Mac login, is never stored by Arah, and cannot be recovered if lost.")
                .font(.callout)
                .foregroundStyle(.secondary)

            SecureField("Backup passphrase (min 12 chars)", text: $pass1)
                .textFieldStyle(.roundedBorder)
            SecureField("Confirm passphrase", text: $pass2)
                .textFieldStyle(.roundedBorder)

            if let errorText {
                Text(errorText).font(.caption).foregroundStyle(.red)
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(isExporting ? "Exporting…" : "Choose Location & Export") {
                    startExport()
                }
                .buttonStyle(.borderedProminent)
                .disabled(isExporting)
            }
        }
        .padding(20)
        .frame(width: 460)
    }

    private func startExport() {
        errorText = nil
        let validated: SensitiveBytes
        do {
            validated = try BackupService.validateNewPassphrase(pass1, confirmation: pass2)
        } catch {
            errorText = error.localizedDescription
            return
        }

        let panel = NSSavePanel()
        panel.title = "Save Encrypted Arah Backup"
        panel.nameFieldStringValue = BackupService.defaultBackupFilename(now: store.clock.now, calendar: store.calendar)
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else {
            validated.clear()
            return
        }

        isExporting = true
        Task {
            defer { validated.clear() }
            do {
                try await store.exportBackup(to: url, passphrase: validated)
                pass1 = ""
                pass2 = ""
                dismiss()
            } catch {
                errorText = error.localizedDescription
                isExporting = false
            }
        }
    }
}

// MARK: - Restore Backup Sheet

struct RestoreBackupSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var selectedURL: URL?
    @State private var passphrase = ""
    @State private var preview: BackupPreview?
    @State private var isWorking = false
    @State private var errorText: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Restore from Encrypted Backup")
                .font(.title3.weight(.semibold))
            Text("Select an `.arahbackup` file and enter its passphrase to preview its contents before replacing any vault.")
                .font(.callout)
                .foregroundStyle(.secondary)

            HStack {
                Text(selectedURL?.lastPathComponent ?? "No file selected")
                    .font(.callout)
                    .foregroundStyle(selectedURL == nil ? .secondary : .primary)
                    .lineLimit(1)
                Spacer()
                Button("Choose Backup…") { pickFile() }
            }

            SecureField("Backup passphrase", text: $passphrase)
                .textFieldStyle(.roundedBorder)

            if let errorText {
                Text(errorText).font(.caption).foregroundStyle(.red)
            }

            if let p = preview {
                GroupBox("Backup Preview") {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Goals: \(p.goalCount) · Tasks: \(p.taskCount) · Entries: \(p.entryCount) · References: \(p.libraryNoteCount) · Files: \(p.linkedFileCount) · Events: \(p.eventCount)")
                            .font(.callout.monospacedDigit())
                        if let earliest = p.earliestDay, let latest = p.latestDay {
                            Text("Date range: \(earliest.stringValue) to \(latest.stringValue)")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Text("Restoring creates a brand-new encrypted vault with a new local Keychain key. Your existing vault is kept for rollback until you discard it.")
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .padding(.top, 4)
                    }
                    .padding(6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                if preview == nil {
                    Button(isWorking ? "Checking…" : "Verify & Preview") {
                        inspect()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(selectedURL == nil || passphrase.isEmpty || isWorking)
                } else {
                    Button(isWorking ? "Restoring…" : "Replace & Restore Vault") {
                        performRestore()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isWorking)
                }
            }
        }
        .padding(20)
        .frame(width: 500)
    }

    private func pickFile() {
        let panel = NSOpenPanel()
        panel.title = "Select Arah Encrypted Backup"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK {
            selectedURL = panel.url
            preview = nil
            errorText = nil
        }
    }

    private func inspect() {
        guard let url = selectedURL else { return }
        errorText = nil
        isWorking = true
        let pass = SensitiveBytes(Array(passphrase.utf8))
        Task.detached {
            defer { pass.clear() }
            do {
                let p = try BackupService.inspectBackup(url: url, passphrase: pass)
                await MainActor.run {
                    self.preview = p
                    self.isWorking = false
                }
            } catch {
                await MainActor.run {
                    self.errorText = error.localizedDescription
                    self.isWorking = false
                }
            }
        }
    }

    private func performRestore() {
        guard let url = selectedURL else { return }
        errorText = nil
        isWorking = true
        let pass = SensitiveBytes(Array(passphrase.utf8))
        Task {
            defer { pass.clear() }
            do {
                try await store.performRestore(from: url, passphrase: pass)
                passphrase = ""
                dismiss()
            } catch {
                errorText = error.localizedDescription
                isWorking = false
            }
        }
    }
}
