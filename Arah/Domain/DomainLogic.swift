import Foundation

// MARK: - Errors

enum DomainValidationError: LocalizedError, Sendable, Equatable {
    case selfParent
    case cycleDetected
    case invalidLevelOrder(parent: GoalLevel, child: GoalLevel)
    case periodMustOverlapParent
    case invalidDateRange
    case invalidTimeRange
    case invalidTargetValue
    case emptyTitle
    case missingRecurrenceWeekdays
    case goalNotFound

    var errorDescription: String? {
        switch self {
        case .selfParent:
            return "A goal cannot be its own parent."
        case .cycleDetected:
            return "This move would create a cycle in your goal hierarchy."
        case .invalidLevelOrder(let parent, let child):
            return "A \(child.displayName) goal cannot sit above or at the same level as a \(parent.displayName) goal."
        case .periodMustOverlapParent:
            return "The child goal's period must overlap its dated parent's period."
        case .invalidDateRange:
            return "End date must be on or after start date."
        case .invalidTimeRange:
            return "Timed tasks require both start and end times on one day, with end after start."
        case .invalidTargetValue:
            return "Target value must be greater than zero."
        case .emptyTitle:
            return "Please enter a title."
        case .missingRecurrenceWeekdays:
            return "Choose at least one weekday for a weekly recurring task."
        case .goalNotFound:
            return "The referenced goal could not be found."
        }
    }
}

// MARK: - Goal Hierarchy & Validation

enum GoalHierarchy {
    static func validate(
        goalID: UUID,
        level: GoalLevel,
        parentID: UUID?,
        periodStart: LocalDay?,
        periodEnd: LocalDay?,
        allGoals: [Goal]
    ) throws {
        if let s = periodStart, let e = periodEnd, s > e {
            throw DomainValidationError.invalidDateRange
        }
        if (periodStart == nil) != (periodEnd == nil) {
            throw DomainValidationError.invalidDateRange
        }

        guard let parentID else { return }
        if parentID == goalID {
            throw DomainValidationError.selfParent
        }

        let byID = Dictionary(uniqueKeysWithValues: allGoals.map { ($0.id, $0) })
        guard let parent = byID[parentID] else {
            throw DomainValidationError.goalNotFound
        }

        // Prevent cycles: walk ancestors from proposed parent
        var cursor: UUID? = parentID
        var visited = Set<UUID>()
        while let current = cursor {
            if current == goalID {
                throw DomainValidationError.cycleDetected
            }
            if !visited.insert(current).inserted {
                throw DomainValidationError.cycleDetected
            }
            cursor = byID[current]?.parentID
        }

        // Parent level must strictly precede child level
        guard parent.level.rank < level.rank else {
            throw DomainValidationError.invalidLevelOrder(parent: parent.level, child: level)
        }

        // If parent is dated and child is dated, periods must overlap
        if let parentRange = parent.dateRange,
           let s = periodStart, let e = periodEnd {
            let childRange = DateRange(start: s, end: e)
            if !childRange.overlaps(parentRange) {
                throw DomainValidationError.periodMustOverlapParent
            }
        }
    }

    static func ancestors(of goalID: UUID, in allGoals: [Goal]) -> [Goal] {
        let byID = Dictionary(uniqueKeysWithValues: allGoals.map { ($0.id, $0) })
        var chain: [Goal] = []
        var cursor = byID[goalID]?.parentID
        var visited = Set<UUID>()
        while let current = cursor, visited.insert(current).inserted, let goal = byID[current] {
            chain.append(goal)
            cursor = goal.parentID
        }
        return chain.reversed()
    }

    static func pathString(of goalID: UUID, in allGoals: [Goal], includeSelf: Bool = true) -> String {
        let byID = Dictionary(uniqueKeysWithValues: allGoals.map { ($0.id, $0) })
        var parts = ancestors(of: goalID, in: allGoals).map(\.title)
        if includeSelf, let selfGoal = byID[goalID] {
            parts.append(selfGoal.title)
        }
        return parts.joined(separator: " › ")
    }

    static func previewMovePath(moving goalID: UUID, under newParentID: UUID?, in allGoals: [Goal]) -> String {
        let byID = Dictionary(uniqueKeysWithValues: allGoals.map { ($0.id, $0) })
        guard let goal = byID[goalID] else { return "" }
        guard let newParentID else { return goal.title }
        let parentPath = pathString(of: newParentID, in: allGoals, includeSelf: true)
        return parentPath.isEmpty ? goal.title : "\(parentPath) › \(goal.title)"
    }

    static func descendantIDs(of rootID: UUID, in allGoals: [Goal]) -> Set<UUID> {
        var childrenMap: [UUID: [UUID]] = [:]
        for g in allGoals {
            if let pid = g.parentID {
                childrenMap[pid, default: []].append(g.id)
            }
        }
        var result = Set<UUID>()
        var stack = childrenMap[rootID] ?? []
        while let next = stack.popLast() {
            if result.insert(next).inserted {
                stack.append(contentsOf: childrenMap[next] ?? [])
            }
        }
        return result
    }

    static func annualAncestor(of goalID: UUID, in allGoals: [Goal]) -> Goal? {
        let byID = Dictionary(uniqueKeysWithValues: allGoals.map { ($0.id, $0) })
        if let g = byID[goalID], g.level == .year { return g }
        return ancestors(of: goalID, in: allGoals).last { $0.level == .year }
    }

    static func openDescendantCount(of rootID: UUID, in allGoals: [Goal], tasks: [TaskItem]) -> Int {
        let desc = descendantIDs(of: rootID, in: allGoals)
        let byID = Dictionary(uniqueKeysWithValues: allGoals.map { ($0.id, $0) })
        let openGoals = desc.filter { id in
            guard let g = byID[id] else { return false }
            return !g.isArchived && g.state != .completed
        }.count
        let family = desc.union([rootID])
        let openTasks = tasks.filter { t in
            guard let gid = t.goalID, family.contains(gid) else { return false }
            return t.state == .open && !t.isSkipped
        }.count
        return openGoals + openTasks
    }
}

// MARK: - Progress & Attention Calculation

enum ProgressCalculator {
    static func manualPercent(for goal: Goal) -> Double {
        switch goal.progressMode {
        case .manualPercent:
            return min(100, max(0, goal.manualPercent))
        case .manualValue:
            guard goal.manualTarget > 0 else { return 0 }
            let raw = (goal.manualCurrent / goal.manualTarget) * 100.0
            return min(100, max(0, raw))
        case .automatic:
            return 0
        }
    }

    /// Computes bottom-up progress snapshots for all goals plus the 7-full-planning-day
    /// "Needs attention" label.
    static func computeSnapshots(
        goals: [Goal],
        tasks: [TaskItem],
        entries: [Entry],
        events: [EventRecord],
        today: LocalDay,
        calendar: PlanningCalendar = .shared
    ) -> [UUID: GoalProgressSnapshot] {
        let byID = Dictionary(uniqueKeysWithValues: goals.map { ($0.id, $0) })
        var childrenByParent: [UUID: [Goal]] = [:]
        for g in goals where !g.isArchived {
            if let pid = g.parentID {
                childrenByParent[pid, default: []].append(g)
            }
        }
        var tasksByGoal: [UUID: [TaskItem]] = [:]
        for t in tasks where t.state != .canceled && !t.isSkipped {
            if let gid = t.goalID {
                tasksByGoal[gid, default: []].append(t)
            }
        }

        // Memoized recursive progress computation (safe against accidental cycles)
        var effectiveCache: [UUID: Double] = [:]
        var underlyingCache: [UUID: Double?] = [:]
        var emptyAutoCache: [UUID: Bool] = [:]
        var visiting = Set<UUID>()

        func compute(_ goalID: UUID) -> Double {
            if let cached = effectiveCache[goalID] { return cached }
            guard let goal = byID[goalID], visiting.insert(goalID).inserted else { return 0 }
            defer { visiting.remove(goalID) }

            let underlying: Double?
            var isEmptyAuto = false

            switch goal.progressMode {
            case .manualPercent, .manualValue:
                underlying = manualPercent(for: goal)
            case .automatic:
                // Equal-weight mean of direct unarchived child goals (including paused)
                // and direct uncanceled tasks (done = 100, open = 0).
                let directChildren = childrenByParent[goalID] ?? []
                let directTasks = tasksByGoal[goalID] ?? []
                var values: [Double] = []
                values.reserveCapacity(directChildren.count + directTasks.count)
                for child in directChildren {
                    values.append(compute(child.id))
                }
                for task in directTasks {
                    values.append(task.state == .done ? 100.0 : 0.0)
                }
                if values.isEmpty {
                    isEmptyAuto = true
                    underlying = nil
                } else {
                    underlying = values.reduce(0, +) / Double(values.count)
                }
            }

            let effective: Double
            if goal.state == .completed {
                effective = 100.0
            } else {
                effective = underlying ?? 0.0
            }

            underlyingCache[goalID] = underlying
            effectiveCache[goalID] = effective
            emptyAutoCache[goalID] = isEmptyAuto
            return effective
        }

        for g in goals {
            _ = compute(g.id)
        }

        // Pre-index last activity day per goal for Needs attention calculation
        var lastActivityByGoal: [UUID: LocalDay] = [:]
        func bump(_ goalID: UUID, day: LocalDay) {
            if let existing = lastActivityByGoal[goalID] {
                if day > existing { lastActivityByGoal[goalID] = day }
            } else {
                lastActivityByGoal[goalID] = day
            }
        }

        for g in goals {
            bump(g.id, day: calendar.localDay(from: g.createdAt))
        }
        for e in entries {
            for gid in e.goalIDs {
                bump(gid, day: e.localDay)
            }
        }
        for t in tasks {
            if let gid = t.goalID, t.state == .done, let completedAt = t.completedAt {
                bump(gid, day: calendar.localDay(from: completedAt))
            }
        }
        for ev in events where ev.entityType == "goal" && ev.action == "progress_updated" {
            bump(ev.entityID, day: ev.eventDay)
        }

        var result: [UUID: GoalProgressSnapshot] = [:]
        for g in goals {
            let eff = effectiveCache[g.id] ?? 0
            let und = underlyingCache[g.id] ?? nil
            let isEmpty = emptyAutoCache[g.id] ?? false
            let pendingConfirm = g.state != .completed && !isEmpty && (und ?? 0) >= 99.999

            // Quiet "Needs attention" after 7 full planning days without linked entry,
            // task completion, or progress update anywhere in the active goal's subtree.
            // Ignore future, paused, completed, and archived goals.
            let isEligible = !g.isArchived && g.state == .active && (g.periodStart == nil || g.periodStart! <= today)
            let needsAttention: Bool
            if isEligible {
                let subtree = GoalHierarchy.descendantIDs(of: g.id, in: goals).union([g.id])
                let latest = subtree.compactMap { lastActivityByGoal[$0] }.max() ?? calendar.localDay(from: g.createdAt)
                needsAttention = calendar.daysBetween(latest, and: today) >= 7
            } else {
                needsAttention = false
            }

            result[g.id] = GoalProgressSnapshot(
                underlyingPercent: und,
                effectivePercent: eff,
                isEmptyAutomatic: isEmpty,
                isPendingCompletionConfirmation: pendingConfirm,
                needsAttention: needsAttention
            )
        }
        return result
    }
}

// MARK: - Scheduling Helpers

enum SchedulingLogic {
    static func validateTimes(plannedDay: LocalDay?, startMinutes: Int?, endMinutes: Int?) throws {
        let hasStart = startMinutes != nil
        let hasEnd = endMinutes != nil
        if hasStart != hasEnd {
            throw DomainValidationError.invalidTimeRange
        }
        guard let start = startMinutes, let end = endMinutes else { return }
        guard plannedDay != nil,
              (0..<1440).contains(start),
              (1...1440).contains(end),
              end > start
        else {
            throw DomainValidationError.invalidTimeRange
        }
    }

    /// Adjacent blocks (e.g. 08:00–08:30 and 08:30–09:00) do NOT overlap.
    static func overlappingTasks(
        for day: LocalDay,
        startMinutes: Int,
        endMinutes: Int,
        excludingTaskID: UUID?,
        in tasks: [TaskItem]
    ) -> [TaskItem] {
        tasks.filter { task in
            guard task.id != excludingTaskID,
                  task.state != .canceled,
                  !task.isSkipped,
                  task.plannedDay == day,
                  let s = task.startMinutes,
                  let e = task.endMinutes
            else { return false }
            return startMinutes < e && s < endMinutes
        }
    }

    static func snapTo15Minutes(_ minutes: Int) -> Int {
        let snapped = ((minutes + 7) / 15) * 15
        return max(0, min(23 * 60 + 45, snapped))
    }

    static func isOverdue(_ task: TaskItem, today: LocalDay) -> Bool {
        guard task.state == .open, !task.isSkipped, let due = task.dueDay else { return false }
        return due < today
    }

    static func isOutOfGoalPeriod(task: TaskItem, goal: Goal?) -> Bool {
        guard let goal, let range = goal.dateRange else { return false }
        if let planned = task.plannedDay, !range.contains(planned) {
            return true
        }
        if let due = task.dueDay, !range.contains(due) {
            return true
        }
        return false
    }

    static func plannedMinutes(on day: LocalDay, tasks: [TaskItem]) -> Int {
        tasks.filter { $0.plannedDay == day && $0.state != .canceled && !$0.isSkipped && $0.isTimed }
            .reduce(0) { $0 + $1.durationMinutes }
    }

    static func carryoverTasks(before today: LocalDay, tasks: [TaskItem]) -> [TaskItem] {
        tasks.filter {
            $0.state == .open && !$0.isSkipped && ($0.plannedDay.map { $0 < today } ?? false)
        }
        .sorted { ($0.plannedDay ?? today) < ($1.plannedDay ?? today) }
    }

    /// Returns up to `limit` (default 5) urgent open tasks nearest their target/due date.
    /// Ranking: overdue first (earliest due date), then upcoming due dates, then near-term
    /// priorities / planned tasks within the next 7 days.
    static func urgentTasks(today: LocalDay, tasks: [TaskItem], limit: Int = 5, calendar: PlanningCalendar = .shared) -> [TaskItem] {
        let horizon = calendar.addingDays(7, to: today)
        let candidates = tasks.filter { task in
            guard task.state == .open, !task.isSkipped else { return false }
            if task.dueDay != nil { return true }
            if task.isPriority { return true }
            if let planned = task.plannedDay, planned <= horizon { return true }
            return false
        }

        let sorted = candidates.sorted { a, b in
            let aDue = a.dueDay
            let bDue = b.dueDay

            // Bucket: 0 = overdue, 1 = has due date >= today, 2 = priority without due, 3 = planned soon
            func bucket(_ t: TaskItem) -> Int {
                if let d = t.dueDay {
                    return d < today ? 0 : 1
                }
                if t.isPriority { return 2 }
                return 3
            }

            let ba = bucket(a)
            let bb = bucket(b)
            if ba != bb { return ba < bb }

            if let da = aDue, let db = bDue, da != db { return da < db }
            if a.isPriority != b.isPriority { return a.isPriority && !b.isPriority }

            let pa = a.plannedDay ?? LocalDay(year: 9999, month: 12, day: 31)
            let pb = b.plannedDay ?? LocalDay(year: 9999, month: 12, day: 31)
            if pa != pb { return pa < pb }

            return a.title.localizedCaseInsensitiveCompare(b.title) == .orderedAscending
        }

        return Array(sorted.prefix(max(0, limit)))
    }
}

// MARK: - Recurrence Engine

enum RecurrenceEngine {
    /// Generates missing occurrences lazily through `horizonEnd` (caller passes visibleEnd + 30 days).
    /// Respects `(seriesID, originalOccurrenceDay)` uniqueness and `skippedDays`.
    static func missingOccurrences(
        for series: TaskSeries,
        through horizonEnd: LocalDay,
        existingKeys: Set<String>,
        calendar: PlanningCalendar = .shared
    ) -> [TaskItem] {
        let effectiveEnd = series.endDay.map { min($0, horizonEnd) } ?? horizonEnd
        guard series.startDay <= effectiveEnd else { return [] }

        var generated: [TaskItem] = []
        var cursor = series.startDay
        while cursor <= effectiveEnd {
            if matches(series: series, day: cursor, calendar: calendar),
               !series.skippedDays.contains(cursor) {
                let key = occurrenceKey(seriesID: series.id, originalDay: cursor)
                if !existingKeys.contains(key) {
                    let now = Date()
                    generated.append(TaskItem(
                        id: UUID(),
                        goalID: series.goalID,
                        title: series.title,
                        details: series.details,
                        dueDay: nil,
                        plannedDay: cursor,
                        startMinutes: series.startMinutes,
                        endMinutes: series.endMinutes,
                        state: .open,
                        completedAt: nil,
                        isPriority: false,
                        recurrenceID: series.id,
                        originalOccurrenceDay: cursor,
                        isSkipped: false,
                        sortOrder: 0,
                        createdAt: now,
                        updatedAt: now
                    ))
                }
            }
            cursor = calendar.addingDays(1, to: cursor)
        }
        return generated
    }

    static func occurrenceKey(seriesID: UUID, originalDay: LocalDay) -> String {
        "\(seriesID.uuidString)::\(originalDay.stringValue)"
    }

    static func matches(series: TaskSeries, day: LocalDay, calendar: PlanningCalendar = .shared) -> Bool {
        guard day >= series.startDay else { return false }
        if let end = series.endDay, day > end { return false }
        let weekday = calendar.isoWeekday(of: day) // 1 = Mon ... 7 = Sun
        switch series.pattern {
        case .daily:
            return true
        case .weekdays:
            return (1...5).contains(weekday)
        case .weekly:
            let mask = 1 << (weekday - 1)
            return (series.weekdayMask & mask) != 0
        }
    }

    static func weekdayMask(for weekdays: Set<Int>) -> Int {
        var mask = 0
        for d in weekdays where (1...7).contains(d) {
            mask |= (1 << (d - 1))
        }
        return mask
    }
}
