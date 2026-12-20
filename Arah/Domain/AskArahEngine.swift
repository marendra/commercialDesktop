import Foundation

// MARK: - Supported Questions & Queries

enum AskIntent: String, CaseIterable, Identifiable, Sendable {
    case annualGoals = "annual_goals"
    case goalsNeedingAttention = "goals_needing_attention"
    case prioritiesToday = "priorities_today"
    case achievedYesterday = "achieved_yesterday"
    case decisionsLastWeek = "decisions_last_week"
    case findReference = "find_reference"
    case weekSummary = "week_summary"

    var id: String { rawValue }

    var buttonTitle: String {
        switch self {
        case .annualGoals: return "Goals this year"
        case .goalsNeedingAttention: return "Needs attention"
        case .prioritiesToday: return "Priorities today"
        case .achievedYesterday: return "Achieved yesterday"
        case .decisionsLastWeek: return "Decisions last week"
        case .findReference: return "Find reference"
        case .weekSummary: return "Summarize week"
        }
    }

    var sampleQuestion: String {
        switch self {
        case .annualGoals: return "What are my goals this year?"
        case .goalsNeedingAttention: return "Which goals need attention?"
        case .prioritiesToday: return "What are my priorities today?"
        case .achievedYesterday: return "What did I achieve yesterday?"
        case .decisionsLastWeek: return "What decisions did I make last week?"
        case .findReference: return "Find my Medco contract."
        case .weekSummary: return "Summarize my week."
        }
    }

    var systemImage: String {
        switch self {
        case .annualGoals: return "target"
        case .goalsNeedingAttention: return "clock.badge.exclamationmark"
        case .prioritiesToday: return "star"
        case .achievedYesterday: return "checkmark.seal"
        case .decisionsLastWeek: return "signpost.right"
        case .findReference: return "books.vertical"
        case .weekSummary: return "calendar.day.timeline.left"
        }
    }
}

struct AskQuery: Equatable, Sendable {
    var intent: AskIntent
    var period: DateRange?
    var subject: String?
    var includeArchived: Bool = false

    static func preset(
        _ intent: AskIntent,
        today: LocalDay,
        calendar: PlanningCalendar = .shared
    ) -> AskQuery {
        switch intent {
        case .annualGoals:
            return AskQuery(intent: intent, period: calendar.yearRange(containing: today), subject: nil, includeArchived: false)
        case .goalsNeedingAttention:
            return AskQuery(intent: intent, period: nil, subject: nil, includeArchived: false)
        case .prioritiesToday:
            return AskQuery(intent: intent, period: DateRange(start: today, end: today), subject: nil, includeArchived: false)
        case .achievedYesterday:
            let y = calendar.addingDays(-1, to: today)
            return AskQuery(intent: intent, period: DateRange(start: y, end: y), subject: nil, includeArchived: false)
        case .decisionsLastWeek:
            let thisMonday = calendar.weekRange(containing: today).start
            let lastMonday = calendar.addingDays(-7, to: thisMonday)
            return AskQuery(intent: intent, period: calendar.weekRange(containing: lastMonday), subject: nil, includeArchived: false)
        case .findReference:
            return AskQuery(intent: intent, period: nil, subject: nil, includeArchived: false)
        case .weekSummary:
            return AskQuery(intent: intent, period: calendar.weekRange(containing: today), subject: nil, includeArchived: false)
        }
    }
}

// MARK: - Sources & Structured Answers

enum AskSourceTarget: Hashable, Sendable {
    case goal(UUID)
    case task(UUID)
    case entry(UUID)
    case libraryNote(UUID)
    case linkedFile(UUID)

    var stableID: String {
        switch self {
        case .goal(let id): return "goal:\(id.uuidString)"
        case .task(let id): return "task:\(id.uuidString)"
        case .entry(let id): return "entry:\(id.uuidString)"
        case .libraryNote(let id): return "library:\(id.uuidString)"
        case .linkedFile(let id): return "file:\(id.uuidString)"
        }
    }
}

struct AskSourceItem: Identifiable, Hashable, Sendable {
    var id: String { target.stableID }
    let target: AskSourceTarget
    let badge: String
    let title: String
    let detail: String
    let day: LocalDay?
}

struct AskAnswerSection: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let note: String?
    let items: [AskSourceItem]
}

struct AskAnswer: Equatable, Sendable {
    let query: AskQuery
    let headline: String
    let periodLabel: String
    let summary: String
    let caveat: String?
    let sections: [AskAnswerSection]
    let hasPendingDraftWarning: Bool
    let canBroadenSearch: Bool

    var allSources: [AskSourceItem] {
        var seen = Set<String>()
        var result: [AskSourceItem] = []
        for section in sections {
            for item in section.items where seen.insert(item.id).inserted {
                result.append(item)
            }
        }
        return result
    }

    var totalMatchCount: Int {
        allSources.count
    }

    /// Concise excerpt bundle for optional on-device summarization.
    /// Includes explicit stable source IDs so model output can be validated strictly.
    func excerptPayloadForLocalSummary(maxItems: Int = 18) -> String {
        let items = Array(allSources.prefix(maxItems))
        guard !items.isEmpty else { return "" }
        return items.map { item in
            let dayText = item.day.map { " [\($0.stringValue)]" } ?? ""
            return "[\(item.id)] (\(item.badge))\(dayText) \(item.title) — \(item.detail)"
        }.joined(separator: "\n")
    }
}

enum AskParseResult: Equatable, Sendable {
    case resolved(AskQuery)
    case clarify(message: String, choices: [AskQuery])
}

// MARK: - Parser (Deterministic English + Follow-Ups)

enum AskParser {
    static func parse(
        _ rawText: String,
        today: LocalDay,
        currentContext: AskQuery? = nil,
        calendar: PlanningCalendar = .shared
    ) -> AskParseResult {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return .clarify(
                message: "Pick a question below or ask about your goals, priorities, yesterday’s achievements, decisions, or Knowledge Base references.",
                choices: AskIntent.allCases.map { AskQuery.preset($0, today: today, calendar: calendar) }
            )
        }

        let lower = trimmed.lowercased()
        let includeArchived = lower.contains("archived") || lower.contains("include archived")

        // Follow-up narrowing when an Ask panel query is already open (e.g. "Which of those relate to Medco?")
        if let ctx = currentContext,
           (lower.hasPrefix("which of those") || lower.hasPrefix("only ") || lower.hasPrefix("filter ") || lower.hasPrefix("about ")) {
            if let subject = extractSubject(from: trimmed) {
                var narrowed = ctx
                narrowed.subject = subject
                return .resolved(narrowed)
            }
        }

        let periodOverride = extractPeriod(from: lower, today: today, calendar: calendar)
        let subject = extractSubject(from: trimmed)

        // Intent classification
        if lower.contains("need attention") || lower.contains("needs attention") || lower.contains("neglected") || lower.contains("inactive") || lower.contains("stale goal") {
            var q = AskQuery.preset(.goalsNeedingAttention, today: today, calendar: calendar)
            q.subject = subject
            q.includeArchived = includeArchived
            return .resolved(q)
        }

        if lower.contains("decision") || lower.contains("decide") || lower.contains("decided") {
            var q = AskQuery.preset(.decisionsLastWeek, today: today, calendar: calendar)
            if let periodOverride { q.period = periodOverride }
            q.subject = subject
            return .resolved(q)
        }

        if lower.contains("priorit") || lower.contains("what matters") || lower.contains("focus today") {
            var q = AskQuery.preset(.prioritiesToday, today: today, calendar: calendar)
            if let periodOverride { q.period = periodOverride }
            q.subject = subject
            return .resolved(q)
        }

        if lower.contains("achiev") || lower.contains("accomplish") || lower.contains("did i finish") || lower.contains("done yesterday") || lower.contains("completed yesterday") {
            var q = AskQuery.preset(.achievedYesterday, today: today, calendar: calendar)
            if let periodOverride { q.period = periodOverride }
            q.subject = subject
            return .resolved(q)
        }

        if lower.contains("summarize") || lower.contains("summary") || lower.contains("my week") || lower.contains("this week") && !lower.contains("decision") {
            var q = AskQuery.preset(.weekSummary, today: today, calendar: calendar)
            if let periodOverride { q.period = periodOverride }
            q.subject = subject
            return .resolved(q)
        }

        if lower.contains("find ") || lower.contains("locate ") || lower.contains("contract") || lower.contains("gsa") || lower.contains("pricing") || lower.contains("reference") || lower.contains("playbook") || lower.contains("knowledge base") || lower.contains("document") || lower.contains("file") {
            var q = AskQuery.preset(.findReference, today: today, calendar: calendar)
            q.subject = subject ?? cleanStandaloneSubject(trimmed)
            return .resolved(q)
        }

        if lower.contains("goal") && (lower.contains("year") || lower.contains("annual") || lower.contains("progress") || lower.contains("202")) {
            var q = AskQuery.preset(.annualGoals, today: today, calendar: calendar)
            if let periodOverride { q.period = periodOverride }
            q.subject = subject
            q.includeArchived = includeArchived
            return .resolved(q)
        }

        // Ambiguous short phrase (e.g. "Medco" or "GanoAi") -> ask for clarification rather than guessing
        let topic = cleanStandaloneSubject(trimmed) ?? trimmed
        var decisionsChoice = AskQuery.preset(.decisionsLastWeek, today: today, calendar: calendar)
        decisionsChoice.subject = topic
        var refChoice = AskQuery.preset(.findReference, today: today, calendar: calendar)
        refChoice.subject = topic
        var weekChoice = AskQuery.preset(.weekSummary, today: today, calendar: calendar)
        weekChoice.subject = topic

        return .clarify(
            message: "What would you like to know about “\(topic)”?",
            choices: [decisionsChoice, refChoice, weekChoice]
        )
    }

    private static func extractPeriod(from lower: String, today: LocalDay, calendar: PlanningCalendar) -> DateRange? {
        if lower.contains("yesterday") {
            let y = calendar.addingDays(-1, to: today)
            return DateRange(start: y, end: y)
        }
        if lower.contains("today") {
            return DateRange(start: today, end: today)
        }
        if lower.contains("last week") || lower.contains("previous week") {
            let thisMonday = calendar.weekRange(containing: today).start
            let lastMonday = calendar.addingDays(-7, to: thisMonday)
            return calendar.weekRange(containing: lastMonday)
        }
        if lower.contains("this week") {
            return calendar.weekRange(containing: today)
        }
        if lower.contains("last year") {
            let d = LocalDay(year: today.year - 1, month: 1, day: 1)
            return calendar.yearRange(containing: d)
        }
        if lower.contains("this year") {
            return calendar.yearRange(containing: today)
        }
        if let yearMatch = lower.range(of: #"\b(20\d{2})\b"#, options: .regularExpression),
           let year = Int(lower[yearMatch]) {
            return calendar.yearRange(containing: LocalDay(year: year, month: 1, day: 1))
        }
        return nil
    }

    private static func extractSubject(from text: String) -> String? {
        let patterns = [
            #"(?i)(?:about|regarding|relate to|related to|for|on)\s+(?:the\s+|my\s+)?(.+?)(?:\s+(?:last week|this week|yesterday|today|this year|last year|in 20\d{2}))?[\?\.\!]*$"#,
            #"(?i)(?:find|locate|search for|open)\s+(?:my\s+|the\s+)?(.+?)[\?\.\!]*$"#,
            #"(?i)(?:only|filter)\s+(.+?)[\?\.\!]*$"#
        ]
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern),
               let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
               match.numberOfRanges > 1,
               let range = Range(match.range(at: 1), in: text) {
                let candidate = text[range]
                    .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
                let stopwords: Set<String> = ["me", "my", "this", "that", "today", "yesterday", "week", "year", "archived", "attention", "goals", "goal", "priorities", "priority", "decisions", "decision", "those", "them"]
                if !candidate.isEmpty && !stopwords.contains(candidate.lowercased()) {
                    return candidate
                }
            }
        }
        return nil
    }

    private static func cleanStandaloneSubject(_ text: String) -> String? {
        let stripped = text
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
        return stripped.isEmpty ? nil : stripped
    }
}

// MARK: - Deterministic Answer Engine (Full-Set Queries, Exact Jakarta Counts)

enum AskArahEngine {
    struct SnapshotInput: Sendable {
        let goals: [Goal]
        let tasks: [TaskItem]
        let entries: [Entry]
        let libraryNotes: [LibraryNote]
        let linkedFiles: [LinkedFile]
        let entryReferences: [UUID: Set<UUID>]
        let progressSnapshots: [UUID: GoalProgressSnapshot]
        let events: [EventRecord]
        let today: LocalDay
        let hasPendingMorningDrafts: Bool
        let hasPendingJournalDrafts: Bool
        let hasPendingLibraryDrafts: Bool
    }

    static func answer(
        query: AskQuery,
        input: SnapshotInput,
        calendar: PlanningCalendar = .shared
    ) -> AskAnswer {
        switch query.intent {
        case .annualGoals:
            return answerAnnualGoals(query: query, input: input, calendar: calendar)
        case .goalsNeedingAttention:
            return answerGoalsNeedingAttention(query: query, input: input, calendar: calendar)
        case .prioritiesToday:
            return answerPrioritiesToday(query: query, input: input, calendar: calendar)
        case .achievedYesterday:
            return answerAchievedYesterday(query: query, input: input, calendar: calendar)
        case .decisionsLastWeek:
            return answerDecisions(query: query, input: input, calendar: calendar)
        case .findReference:
            return answerFindReference(query: query, input: input)
        case .weekSummary:
            return answerWeekSummary(query: query, input: input, calendar: calendar)
        }
    }

    static func broaden(_ query: AskQuery, today: LocalDay, calendar: PlanningCalendar = .shared) -> AskQuery {
        var wider = query
        if wider.period != nil {
            wider.period = nil
        } else if wider.subject != nil {
            wider.subject = nil
        }
        return wider
    }

    // 1. Annual Goals
    private static func answerAnnualGoals(query: AskQuery, input: SnapshotInput, calendar: PlanningCalendar) -> AskAnswer {
        let range = query.period ?? calendar.yearRange(containing: input.today)
        let matching = input.goals.filter { goal in
            guard goal.level == .year else { return false }
            if !query.includeArchived && goal.isArchived { return false }
            if let gRange = goal.dateRange, !gRange.overlaps(range) { return false }
            return matchesSubject(query.subject, texts: [goal.title, goal.purpose, goal.successCriterion])
        }
        .sorted { ($0.periodStart ?? input.today, $0.title) < ($1.periodStart ?? input.today, $1.title) }

        let items = matching.map { goal -> AskSourceItem in
            let snap = input.progressSnapshots[goal.id]
            let archivedLabel = goal.isArchived ? " · Archived" : ""
            return AskSourceItem(
                target: .goal(goal.id),
                badge: goal.state.displayName,
                title: goal.title,
                detail: "\(goal.periodLabel) · \(snap?.displayText ?? "0%")\(archivedLabel)",
                day: goal.periodStart
            )
        }

        let summary: String
        if items.isEmpty {
            summary = "I couldn’t find any annual goals matching this period."
        } else {
            summary = "Found \(items.count) annual goal\(items.count == 1 ? "" : "s") for \(periodDisplay(range, calendar: calendar))."
        }

        return AskAnswer(
            query: query,
            headline: "Annual Goals",
            periodLabel: periodDisplay(range, calendar: calendar),
            summary: summary,
            caveat: query.includeArchived ? "Includes archived goals." : "Archived goals are hidden. Turn on Include archived to see them.",
            sections: items.isEmpty ? [] : [AskAnswerSection(id: "annual", title: "Goals (\(items.count))", note: nil, items: items)],
            hasPendingDraftWarning: false,
            canBroadenSearch: items.isEmpty && (query.period != nil || query.subject != nil)
        )
    }

    // 2. Goals Needing Attention (Existing 7-day inactivity rule)
    private static func answerGoalsNeedingAttention(query: AskQuery, input: SnapshotInput, calendar: PlanningCalendar) -> AskAnswer {
        let attentionGoals = input.goals.filter { goal in
            guard input.progressSnapshots[goal.id]?.needsAttention == true else { return false }
            return matchesSubject(query.subject, texts: [goal.title, goal.purpose])
        }
        .sorted { $0.level.rank < $1.level.rank }

        let items = attentionGoals.map { goal -> AskSourceItem in
            let lastDay = lastActivityDay(for: goal, input: input, calendar: calendar)
            let days = calendar.daysBetween(lastDay, and: input.today)
            return AskSourceItem(
                target: .goal(goal.id),
                badge: "Needs attention",
                title: goal.title,
                detail: "\(goal.level.displayName) · Last activity \(lastDay.stringValue) (\(days) days ago)",
                day: lastDay
            )
        }

        let summary = items.isEmpty
            ? "No active goals have gone 7 or more full planning days without activity."
            : "\(items.count) active goal\(items.count == 1 ? "" : "s") met the 7-day inactivity rule."

        return AskAnswer(
            query: query,
            headline: "Goals Needing Attention",
            periodLabel: "As of \(input.today.stringValue) · WIB",
            summary: summary,
            caveat: "Inactivity alone does not mean a goal is behind schedule. It checks linked entries, task completions, and progress updates in the goal’s subtree.",
            sections: items.isEmpty ? [] : [AskAnswerSection(id: "attention", title: "Inactive Goals (\(items.count))", note: nil, items: items)],
            hasPendingDraftWarning: input.hasPendingMorningDrafts || input.hasPendingJournalDrafts,
            canBroadenSearch: items.isEmpty && query.subject != nil
        )
    }

    // 3. Priorities Today (Separate from Overdue!)
    private static func answerPrioritiesToday(query: AskQuery, input: SnapshotInput, calendar: PlanningCalendar) -> AskAnswer {
        let day = query.period?.start ?? input.today
        let openPriorities = input.tasks.filter { task in
            task.state == .open && !task.isSkipped && task.plannedDay == day && task.isPriority &&
            matchesSubject(query.subject, texts: [task.title, task.details])
        }
        .sorted { ($0.startMinutes ?? 9999) < ($1.startMinutes ?? 9999) }

        let overdue = input.tasks.filter { task in
            SchedulingLogic.isOverdue(task, today: input.today) &&
            !openPriorities.contains(where: { $0.id == task.id }) &&
            matchesSubject(query.subject, texts: [task.title, task.details])
        }
        .sorted { ($0.dueDay ?? input.today) < ($1.dueDay ?? input.today) }

        var sections: [AskAnswerSection] = []
        if !openPriorities.isEmpty {
            sections.append(AskAnswerSection(
                id: "priorities",
                title: "Today’s Open Priorities (\(openPriorities.count))",
                note: nil,
                items: openPriorities.map { taskItem($0, today: input.today, calendar: calendar) }
            ))
        }
        if !overdue.isEmpty {
            sections.append(AskAnswerSection(
                id: "overdue",
                title: "Overdue Tasks (\(overdue.count))",
                note: "Shown separately so deadline urgency stays distinct from today’s chosen priorities.",
                items: overdue.map { taskItem($0, today: input.today, calendar: calendar) }
            ))
        }

        let summary: String
        if openPriorities.isEmpty && overdue.isEmpty {
            summary = "No open priorities or overdue tasks found for \(day.stringValue)."
        } else {
            summary = "\(openPriorities.count) open priorit\(openPriorities.count == 1 ? "y" : "ies") for \(day.stringValue), plus \(overdue.count) separate overdue task\(overdue.count == 1 ? "" : "s")."
        }

        return AskAnswer(
            query: query,
            headline: "Priorities Today",
            periodLabel: "\(day.stringValue) · WIB",
            summary: summary,
            caveat: nil,
            sections: sections,
            hasPendingDraftWarning: input.hasPendingMorningDrafts,
            canBroadenSearch: sections.isEmpty && query.subject != nil
        )
    }

    // 4. Achieved Yesterday (Morning reflection shown SEPARATELY to prevent double-counting!)
    private static func answerAchievedYesterday(query: AskQuery, input: SnapshotInput, calendar: PlanningCalendar) -> AskAnswer {
        let range = query.period ?? {
            let y = calendar.addingDays(-1, to: input.today)
            return DateRange(start: y, end: y)
        }()
        let reflectionDay = calendar.addingDays(1, to: range.end)

        let completedTasks = input.tasks.filter { task in
            task.state == .done && !task.isSkipped &&
            task.completedAt.map { range.contains(calendar.localDay(from: $0)) } == true &&
            matchesSubject(query.subject, texts: [task.title, task.details])
        }
        .sorted { ($0.completedAt ?? .distantPast) < ($1.completedAt ?? .distantPast) }

        let achievements = input.entries.filter { entry in
            entry.type == .achievement && range.contains(entry.localDay) &&
            matchesSubject(query.subject, texts: [entry.body])
        }

        let morningYesterday = input.entries.filter { entry in
            entry.type == .morningAchieved && entry.localDay == reflectionDay &&
            !entry.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            matchesSubject(query.subject, texts: [entry.body])
        }

        var sections: [AskAnswerSection] = []
        if !completedTasks.isEmpty {
            sections.append(AskAnswerSection(
                id: "done-tasks",
                title: "Completed Tasks (\(completedTasks.count))",
                note: nil,
                items: completedTasks.map { task in
                    let doneDay = task.completedAt.map { calendar.localDay(from: $0) }
                    return AskSourceItem(
                        target: .task(task.id),
                        badge: "Done",
                        title: task.title,
                        detail: task.completedAt.map { "Completed \(calendar.formatInstantShort($0))" } ?? "Completed",
                        day: doneDay
                    )
                }
            ))
        }
        if !achievements.isEmpty {
            sections.append(AskAnswerSection(
                id: "achievement-entries",
                title: "Achievement Entries (\(achievements.count))",
                note: nil,
                items: achievements.map { entryItem($0) }
            ))
        }
        if !morningYesterday.isEmpty {
            sections.append(AskAnswerSection(
                id: "morning-yesterday",
                title: "Morning “Yesterday” Reflection (\(reflectionDay.stringValue))",
                note: "Shown separately to avoid double-counting the completed tasks listed above.",
                items: morningYesterday.map { entryItem($0) }
            ))
        }

        let summary: String
        if sections.isEmpty {
            summary = "I couldn’t find completed tasks or achievement notes for \(periodDisplay(range, calendar: calendar))."
        } else {
            summary = "\(completedTasks.count) completed task\(completedTasks.count == 1 ? "" : "s") and \(achievements.count) achievement note\(achievements.count == 1 ? "" : "s") on \(periodDisplay(range, calendar: calendar))."
        }

        return AskAnswer(
            query: query,
            headline: "Achieved Yesterday",
            periodLabel: periodDisplay(range, calendar: calendar),
            summary: summary,
            caveat: nil,
            sections: sections,
            hasPendingDraftWarning: input.hasPendingMorningDrafts || input.hasPendingJournalDrafts,
            canBroadenSearch: sections.isEmpty && (query.period != nil || query.subject != nil)
        )
    }

    // 5. Decisions (Full-set count — NEVER truncated like Quick Find!)
    private static func answerDecisions(query: AskQuery, input: SnapshotInput, calendar: PlanningCalendar) -> AskAnswer {
        let range = query.period
        let matching = input.entries.filter { entry in
            guard entry.type == .decision else { return false }
            if let range, !range.contains(entry.localDay) { return false }
            return matchesEntry(entry, subject: query.subject, input: input)
        }
        .sorted { ($0.localDay, $0.updatedAt) > ($1.localDay, $1.updatedAt) }

        let items = matching.map { entryItem($0) }

        // Gather related Knowledge Base references & linked goals (deduplicated)
        var relatedRefs: [AskSourceItem] = []
        var seenRef = Set<UUID>()
        var relatedGoals: [AskSourceItem] = []
        var seenGoal = Set<UUID>()

        for entry in matching {
            if let refs = input.entryReferences[entry.id] {
                for rid in refs where seenRef.insert(rid).inserted {
                    if let note = input.libraryNotes.first(where: { $0.id == rid }) {
                        relatedRefs.append(AskSourceItem(
                            target: .libraryNote(note.id),
                            badge: note.category,
                            title: note.title,
                            detail: "Related Knowledge Base reference",
                            day: nil
                        ))
                    }
                }
            }
            for gid in entry.goalIDs where seenGoal.insert(gid).inserted {
                if let goal = input.goals.first(where: { $0.id == gid }) {
                    relatedGoals.append(AskSourceItem(
                        target: .goal(goal.id),
                        badge: goal.level.displayName,
                        title: goal.title,
                        detail: "\(goal.periodLabel) · \(input.progressSnapshots[gid]?.displayText ?? "0%")",
                        day: goal.periodStart
                    ))
                }
            }
        }

        var sections: [AskAnswerSection] = []
        if !items.isEmpty {
            sections.append(AskAnswerSection(
                id: "decisions",
                title: "Decisions (\(items.count))",
                note: nil,
                items: items
            ))
        }
        if !relatedRefs.isEmpty {
            sections.append(AskAnswerSection(
                id: "related-refs",
                title: "Related Knowledge Base References (\(relatedRefs.count))",
                note: "Linked references provide context only and do not imply approval.",
                items: relatedRefs
            ))
        }
        if !relatedGoals.isEmpty {
            sections.append(AskAnswerSection(
                id: "linked-goals",
                title: "Linked Goals (\(relatedGoals.count))",
                note: nil,
                items: relatedGoals
            ))
        }

        let periodText = range.map { periodDisplay($0, calendar: calendar) } ?? "All dates · WIB"
        let subjectText = query.subject.map { " matching “\($0)”" } ?? ""
        let summary = items.isEmpty
            ? "I couldn’t find a saved decision for that period\(subjectText)."
            : "You recorded \(items.count) decision\(items.count == 1 ? "" : "s")\(subjectText)."

        return AskAnswer(
            query: query,
            headline: query.subject.map { "Decisions · \($0)" } ?? "Decisions",
            periodLabel: periodText,
            summary: summary,
            caveat: relatedRefs.isEmpty ? nil : "References supply background context; only dated Decision entries confirm decisions.",
            sections: sections,
            hasPendingDraftWarning: input.hasPendingJournalDrafts || input.hasPendingLibraryDrafts,
            canBroadenSearch: items.isEmpty && (query.period != nil || query.subject != nil)
        )
    }

    // 6. Find Knowledge Base Reference & Linked Filenames (NEVER reads external file contents!)
    private static func answerFindReference(query: AskQuery, input: SnapshotInput) -> AskAnswer {
        let matchingRefs = input.libraryNotes.filter { note in
            matchesSubject(query.subject, texts: [note.title, note.category, note.body])
        }
        .sorted { ($0.isPinned ? 0 : 1, $0.updatedAt) < ($1.isPinned ? 0 : 1, $1.updatedAt) }

        let matchingFiles = input.linkedFiles.filter { file in
            matchesSubject(query.subject, texts: [file.displayName, file.note, file.lastKnownPath])
        }
        .sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }

        var sections: [AskAnswerSection] = []
        if !matchingRefs.isEmpty {
            sections.append(AskAnswerSection(
                id: "kb-refs",
                title: "Knowledge Base References (\(matchingRefs.count))",
                note: matchingRefs.count > 1 ? "Multiple references matched. Choose the one you need." : nil,
                items: matchingRefs.map { note in
                    AskSourceItem(
                        target: .libraryNote(note.id),
                        badge: note.category,
                        title: note.title,
                        detail: note.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            ? "Reference note"
                            : String(note.body.replacingOccurrences(of: "\n", with: " ").prefix(90)),
                        day: nil
                    )
                }
            ))
        }
        if !matchingFiles.isEmpty {
            sections.append(AskAnswerSection(
                id: "linked-files",
                title: "Linked Filenames (\(matchingFiles.count))",
                note: "Arah matches filenames and link notes only — it does not read external file contents or infer contract terms.",
                items: matchingFiles.map { file in
                    AskSourceItem(
                        target: .linkedFile(file.id),
                        badge: "File",
                        title: file.displayName,
                        detail: file.lastKnownPath,
                        day: nil
                    )
                }
            ))
        }

        let total = matchingRefs.count + matchingFiles.count
        let summary: String
        if total == 0 {
            summary = query.subject.map { "I couldn’t find a reference or linked file matching “\($0)”." }
                ?? "I couldn’t find any saved Knowledge Base references or linked files."
        } else {
            summary = "Found \(matchingRefs.count) Knowledge Base reference\(matchingRefs.count == 1 ? "" : "s") and \(matchingFiles.count) linked file\(matchingFiles.count == 1 ? "" : "s")."
        }

        return AskAnswer(
            query: query,
            headline: query.subject.map { "Find · \($0)" } ?? "Knowledge Base References",
            periodLabel: "All years · Saved records only",
            summary: summary,
            caveat: "Arah does not read external file contents on disk or OneDrive.",
            sections: sections,
            hasPendingDraftWarning: input.hasPendingLibraryDrafts,
            canBroadenSearch: total == 0 && query.subject != nil
        )
    }

    // 7. Week Summary
    private static func answerWeekSummary(query: AskQuery, input: SnapshotInput, calendar: PlanningCalendar) -> AskAnswer {
        let range = query.period ?? calendar.weekRange(containing: input.today)

        let completed = input.tasks.filter {
            $0.state == .done && !$0.isSkipped &&
            $0.completedAt.map { range.contains(calendar.localDay(from: $0)) } == true &&
            matchesSubject(query.subject, texts: [$0.title, $0.details])
        }
        let openCommitments = input.tasks.filter {
            $0.state == .open && !$0.isSkipped &&
            $0.plannedDay.map { range.contains($0) } == true &&
            matchesSubject(query.subject, texts: [$0.title, $0.details])
        }
        let decisions = input.entries.filter {
            $0.type == .decision && range.contains($0.localDay) &&
            matchesEntry($0, subject: query.subject, input: input)
        }
        let blockers = input.entries.filter {
            $0.type == .blocker && range.contains($0.localDay) &&
            matchesEntry($0, subject: query.subject, input: input)
        }
        let reviewEntries = input.entries.filter {
            ($0.type == .weeklyReflection || $0.type == .weeklyNextSteps) &&
            $0.localDay == range.start &&
            !($0.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }

        var sections: [AskAnswerSection] = []
        if !completed.isEmpty {
            sections.append(AskAnswerSection(
                id: "wk-done", title: "Completed Tasks (\(completed.count))", note: nil,
                items: completed.map { taskItem($0, today: input.today, calendar: calendar) }
            ))
        }
        if !openCommitments.isEmpty {
            sections.append(AskAnswerSection(
                id: "wk-open", title: "Open Commitments (\(openCommitments.count))", note: nil,
                items: openCommitments.map { taskItem($0, today: input.today, calendar: calendar) }
            ))
        }
        if !decisions.isEmpty {
            sections.append(AskAnswerSection(
                id: "wk-decisions", title: "Decisions (\(decisions.count))", note: nil,
                items: decisions.map { entryItem($0) }
            ))
        }
        if !blockers.isEmpty {
            sections.append(AskAnswerSection(
                id: "wk-blockers", title: "Blockers (\(blockers.count))", note: nil,
                items: blockers.map { entryItem($0) }
            ))
        }
        if !reviewEntries.isEmpty {
            sections.append(AskAnswerSection(
                id: "wk-review", title: "Saved Weekly Review & Next Steps",
                note: "Recorded facts above are kept separate from your saved reflection and next steps.",
                items: reviewEntries.map { entryItem($0) }
            ))
        }

        let summary = "\(completed.count) completed · \(openCommitments.count) open · \(decisions.count) decision\(decisions.count == 1 ? "" : "s") · \(blockers.count) blocker\(blockers.count == 1 ? "" : "s")."

        return AskAnswer(
            query: query,
            headline: "Week Summary",
            periodLabel: "\(calendar.isoWeek(of: range.start).label) · \(periodDisplay(range, calendar: calendar))",
            summary: summary,
            caveat: nil,
            sections: sections,
            hasPendingDraftWarning: input.hasPendingMorningDrafts || input.hasPendingJournalDrafts,
            canBroadenSearch: sections.isEmpty && query.subject != nil
        )
    }

    // MARK: - Helpers

    private static func matchesSubject(_ subject: String?, texts: [String]) -> Bool {
        guard let subject = subject?.trimmingCharacters(in: .whitespacesAndNewlines), !subject.isEmpty else {
            return true
        }
        let normalizedSubject = normalizeForMatch(subject)
        let tokens = normalizedSubject.split(separator: " ").map(String.init).filter { !$0.isEmpty }
        guard !tokens.isEmpty else { return true }
        let combined = normalizeForMatch(texts.joined(separator: " "))
        return combined.contains(normalizedSubject) || tokens.allSatisfy { combined.contains($0) }
    }

    private static func normalizeForMatch(_ text: String) -> String {
        text.lowercased()
            .replacingOccurrences(of: "-", with: " ")
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: ".", with: " ")
    }

    private static func matchesEntry(_ entry: Entry, subject: String?, input: SnapshotInput) -> Bool {
        guard let subject = subject?.trimmingCharacters(in: .whitespacesAndNewlines), !subject.isEmpty else {
            return true
        }
        if entry.body.localizedCaseInsensitiveContains(subject) { return true }
        for gid in entry.goalIDs {
            if let g = input.goals.first(where: { $0.id == gid }),
               g.title.localizedCaseInsensitiveContains(subject) {
                return true
            }
        }
        if let refs = input.entryReferences[entry.id] {
            for rid in refs {
                if let r = input.libraryNotes.first(where: { $0.id == rid }),
                   (r.title.localizedCaseInsensitiveContains(subject) || r.category.localizedCaseInsensitiveContains(subject)) {
                    return true
                }
            }
        }
        return false
    }

    private static func taskItem(_ task: TaskItem, today: LocalDay, calendar: PlanningCalendar) -> AskSourceItem {
        let badge: String
        if task.state == .done {
            badge = "Done"
        } else if SchedulingLogic.isOverdue(task, today: today) {
            badge = "Overdue"
        } else if task.isPriority {
            badge = "Priority"
        } else {
            badge = "Open"
        }
        var parts: [String] = []
        if let p = task.plannedDay { parts.append("Planned \(p.stringValue)") }
        if let d = task.dueDay { parts.append("Due \(d.stringValue)") }
        if let t = task.timeLabel { parts.append(t) }
        return AskSourceItem(
            target: .task(task.id),
            badge: badge,
            title: task.title,
            detail: parts.isEmpty ? "Task" : parts.joined(separator: " · "),
            day: task.plannedDay ?? task.dueDay
        )
    }

    private static func entryItem(_ entry: Entry) -> AskSourceItem {
        let preview = String(entry.body.replacingOccurrences(of: "\n", with: " ").prefix(120))
        return AskSourceItem(
            target: .entry(entry.id),
            badge: entry.type.displayName,
            title: preview.isEmpty ? "(Empty)" : preview,
            detail: entry.localDay.stringValue,
            day: entry.localDay
        )
    }

    private static func lastActivityDay(for goal: Goal, input: SnapshotInput, calendar: PlanningCalendar) -> LocalDay {
        let subtree = GoalHierarchy.descendantIDs(of: goal.id, in: input.goals).union([goal.id])
        var latest = calendar.localDay(from: goal.createdAt)
        for g in input.goals where subtree.contains(g.id) {
            let d = calendar.localDay(from: g.createdAt)
            if d > latest { latest = d }
        }
        for e in input.entries where e.goalIDs.contains(where: { subtree.contains($0) }) {
            if e.localDay > latest { latest = e.localDay }
        }
        for t in input.tasks where t.state == .done {
            if let gid = t.goalID, subtree.contains(gid), let c = t.completedAt {
                let d = calendar.localDay(from: c)
                if d > latest { latest = d }
            }
        }
        for ev in input.events where ev.entityType == "goal" && ev.action == "progress_updated" && subtree.contains(ev.entityID) {
            if ev.eventDay > latest { latest = ev.eventDay }
        }
        return latest
    }

    private static func periodDisplay(_ range: DateRange, calendar: PlanningCalendar) -> String {
        if range.start == range.end {
            return "\(range.start.stringValue) · WIB"
        }
        return "\(range.start.stringValue) – \(range.end.stringValue) · WIB"
    }
}
