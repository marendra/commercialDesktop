import SwiftUI

struct WeekView: View {
    @Environment(AppStore.self) private var store
    @State private var overlapAlertTask: TaskItem?
    @State private var overlapRevertState: TaskItem?
    @State private var overlapCount = 0

    private let startHour = 5
    private let endHour = 22
    private let hourHeight: CGFloat = 46

    private var weekDays: [LocalDay] {
        let range = store.calendar.weekRange(containing: store.selectedWeekStart)
        return store.calendar.allDays(in: range)
    }

    private var unscheduledTasks: [TaskItem] {
        store.tasks.filter { $0.isBacklog && $0.state == .open && !$0.isSkipped }
    }

    var body: some View {
        VStack(spacing: 0) {
            weekHeader
            Divider()
            HStack(spacing: 0) {
                unscheduledSidebar
                Divider()
                weekGridScroll
            }
        }
        .alert("Overlapping Time Block", isPresented: Binding(
            get: { overlapAlertTask != nil },
            set: { if !$0 { cancelOverlapMove() } }
        )) {
            Button("Cancel", role: .cancel) { cancelOverlapMove() }
            Button("Schedule anyway") {
                if let pending = overlapAlertTask {
                    overlapAlertTask = nil
                    overlapRevertState = nil
                    Task { try? await store.saveTask(pending) }
                }
            }
        } message: {
            Text("This block overlaps with \(overlapCount) existing scheduled task(s). Do you want to schedule it anyway?")
        }
    }

    private func cancelOverlapMove() {
        overlapAlertTask = nil
        overlapRevertState = nil
    }

    private var weekHeader: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(store.calendar.isoWeek(of: store.selectedWeekStart).label)
                    .font(.title2.weight(.semibold))
                if let first = weekDays.first, let last = weekDays.last {
                    Text("\(store.calendar.formatDisplay(first, style: .medium)) – \(store.calendar.formatDisplay(last, style: .medium))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            HStack(spacing: 6) {
                Button {
                    store.selectedWeekStart = store.calendar.addingDays(-7, to: store.selectedWeekStart)
                    Task { await store.reloadAllData() }
                } label: {
                    Image(systemName: "chevron.left")
                }
                .accessibilityLabel("Previous week")

                Button("This Week") {
                    store.selectedWeekStart = store.calendar.weekRange(containing: store.todayDay).start
                    Task { await store.reloadAllData() }
                }

                Button {
                    store.selectedWeekStart = store.calendar.addingDays(7, to: store.selectedWeekStart)
                    Task { await store.reloadAllData() }
                } label: {
                    Image(systemName: "chevron.right")
                }
                .accessibilityLabel("Next week")
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    private var unscheduledSidebar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Backlog")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Button {
                    store.requestNewTask(plannedDay: nil)
                } label: {
                    Image(systemName: "plus")
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Add unscheduled task")
            }
            .padding(.horizontal, 12)
            .padding(.top, 12)

            if unscheduledTasks.isEmpty {
                Text("No unscheduled tasks.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(unscheduledTasks) { task in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(task.title)
                                    .font(.callout)
                                    .lineLimit(2)
                                if let due = task.dueDay {
                                    Text("Due \(due.stringValue)")
                                        .font(.caption2)
                                        .foregroundStyle(SchedulingLogic.isOverdue(task, today: store.todayDay) ? .red : .secondary)
                                }
                            }
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                            .onTapGesture { store.editingTask = task }
                            .draggable(task.id.uuidString)
                        }
                    }
                    .padding(.horizontal, 12)
                }
            }
            Spacer()
        }
        .frame(width: 185)
    }

    private var weekGridScroll: some View {
        ScrollView([.horizontal, .vertical]) {
            VStack(spacing: 0) {
                // Day headers + planned minutes + all-day row
                HStack(spacing: 0) {
                    Color.clear.frame(width: 52)
                    ForEach(weekDays, id: \.self) { day in
                        dayColumnHeader(day)
                    }
                }
                Divider()

                // Time grid
                HStack(alignment: .top, spacing: 0) {
                    // Hour ruler
                    VStack(spacing: 0) {
                        ForEach(startHour..<endHour, id: \.self) { hour in
                            Text(String(format: "%02d:00", hour))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .frame(width: 52, height: hourHeight, alignment: .topTrailing)
                                .padding(.trailing, 6)
                        }
                    }

                    ForEach(weekDays, id: \.self) { day in
                        dayTimeColumn(day)
                    }
                }
            }
            .padding(.bottom, 20)
        }
    }

    private func dayColumnHeader(_ day: LocalDay) -> some View {
        let isToday = (day == store.todayDay)
        let planned = SchedulingLogic.plannedMinutes(on: day, tasks: store.tasks)
        let allDay = store.tasks.filter { $0.plannedDay == day && $0.isAllDay && !$0.isSkipped && $0.state != .canceled }

        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(store.calendar.formatDisplay(day, style: .shortWeekday))
                    .font(.caption.weight(isToday ? .bold : .semibold))
                    .foregroundStyle(isToday ? .teal : .primary)
                Spacer()
                Text("\(planned)m")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            if !allDay.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(allDay) { task in
                        Button {
                            store.editingTask = task
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: task.state == .done ? "checkmark.circle.fill" : "circle")
                                    .font(.caption2)
                                Text(task.title)
                                    .font(.caption2)
                                    .lineLimit(1)
                                    .strikethrough(task.state == .done)
                            }
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 4))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(6)
        .frame(width: 140, alignment: .topLeading)
        .frame(minHeight: 54, alignment: .top)
        .background(isToday ? Color.teal.opacity(0.06) : Color.clear)
        .overlay(alignment: .trailing) { Divider() }
    }

    private func dayTimeColumn(_ day: LocalDay) -> some View {
        let totalHeight = CGFloat(endHour - startHour) * hourHeight
        let timed = store.tasks.filter { $0.plannedDay == day && $0.isTimed && !$0.isSkipped && $0.state != .canceled }
        let nowMinutes = store.calendar.localMinutesOfDay(from: store.clock.now)
        let isToday = (day == store.todayDay)

        return ZStack(alignment: .topLeading) {
            // Clickable hour slots
            VStack(spacing: 0) {
                ForEach(startHour..<endHour, id: \.self) { hour in
                    Rectangle()
                        .fill(isToday ? Color.teal.opacity(0.03) : Color.clear)
                        .frame(width: 140, height: hourHeight)
                        .overlay(alignment: .top) { Divider().opacity(0.5) }
                        .contentShape(Rectangle())
                        .onTapGesture {
                            store.requestNewTask(plannedDay: day, startMinutes: hour * 60)
                        }
                }
            }

            // Current-time marker on today column
            if isToday && nowMinutes >= startHour * 60 && nowMinutes <= endHour * 60 {
                let y = CGFloat(nowMinutes - startHour * 60) / 60.0 * hourHeight
                HStack(spacing: 0) {
                    Circle().fill(Color.red).frame(width: 6, height: 6)
                    Rectangle().fill(Color.red).frame(height: 1.5)
                }
                .offset(y: y - 3)
                .allowsHitTesting(false)
            }

            // Scheduled timed blocks
            ForEach(timed) { task in
                let s = max(startHour * 60, task.startMinutes ?? startHour * 60)
                let e = min(endHour * 60, task.endMinutes ?? (s + 30))
                let y = CGFloat(s - startHour * 60) / 60.0 * hourHeight
                let h = max(22, CGFloat(max(15, e - s)) / 60.0 * hourHeight)

                VStack(alignment: .leading, spacing: 1) {
                    Text(task.timeLabel ?? "")
                        .font(.system(size: 9).monospacedDigit())
                        .foregroundStyle(.teal)
                    Text(task.title)
                        .font(.caption2.weight(.medium))
                        .lineLimit(2)
                        .strikethrough(task.state == .done)
                }
                .padding(.horizontal, 5)
                .padding(.vertical, 3)
                .frame(width: 132, height: h, alignment: .topLeading)
                .background(
                    (task.state == .done ? Color.secondary.opacity(0.16) : Color.teal.opacity(0.18)),
                    in: RoundedRectangle(cornerRadius: 6)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(Color.teal.opacity(0.45), lineWidth: 1)
                )
                .offset(x: 4, y: y)
                .onTapGesture { store.editingTask = task }
                .draggable(task.id.uuidString)
            }
        }
        .frame(width: 140, height: totalHeight, alignment: .topLeading)
        .overlay(alignment: .trailing) { Divider() }
        .dropDestination(for: String.self) { items, location in
            guard let idString = items.first,
                  let taskID = UUID(uuidString: idString),
                  let task = store.tasks.first(where: { $0.id == taskID })
            else { return false }
            let rawMinutes = startHour * 60 + Int((location.y / hourHeight) * 60.0)
            let snapped = SchedulingLogic.snapTo15Minutes(rawMinutes)
            let duration = task.durationMinutes > 0 ? task.durationMinutes : 30
            let newEnd = min(24 * 60, snapped + duration)
            attemptMove(task: task, toDay: day, start: snapped, end: newEnd)
            return true
        }
    }

    private func attemptMove(task: TaskItem, toDay: LocalDay, start: Int, end: Int) {
        var moved = task
        moved.plannedDay = toDay
        moved.startMinutes = start
        moved.endMinutes = end

        let overlaps = SchedulingLogic.overlappingTasks(
            for: toDay,
            startMinutes: start,
            endMinutes: end,
            excludingTaskID: task.id,
            in: store.tasks
        )
        if !overlaps.isEmpty {
            overlapRevertState = task
            overlapAlertTask = moved
            overlapCount = overlaps.count
        } else {
            Task { try? await store.saveTask(moved) }
        }
    }
}
