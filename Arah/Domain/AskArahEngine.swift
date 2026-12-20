import Foundation

// MARK: - Supported Questions & Queries

enum AskIntentGroup: String, CaseIterable, Identifiable, Sendable {
    case plan = "Plan"
    case reflect = "Reflect"
    case find = "Find"
    var id: String { rawValue }
}

enum AskIntent: String, CaseIterable, Identifiable, Sendable {
    case annualGoals = "annual_goals"
    case goalsNeedingAttention = "goals_needing_attention"
    case prioritiesToday = "priorities_today"
    case achievedYesterday = "achieved_yesterday"
    case decisionsLastWeek = "decisions_last_week"
    case findReference = "find_reference"
    case weekSummary = "week_summary"

    var id: String { rawValue }

    var group: AskIntentGroup {
        switch self {
        case .annualGoals, .goalsNeedingAttention, .prioritiesToday: return .plan
        case .achievedYesterday, .decisionsLastWeek, .weekSummary: return .reflect
        case .findReference: return .find
        }
    }

    /// Short, period-neutral display label for filters and chips.
    var buttonTitle: String {
        switch self {
        case .annualGoals: return "Annual goals"
        case .goalsNeedingAttention: return "Needs attention"
        case .prioritiesToday: return "Priorities"
        case .achievedYesterday: return "Achievements"
        case .decisionsLastWeek: return "Decisions"
        case .findReference: return "Find a reference"
        case .weekSummary: return "Week summary"
        }
    }

    var suggestionTitle: String {
        switch self {
        case .annualGoals: return "Goals this year"
        case .goalsNeedingAttention: return "Needs attention"
        case .prioritiesToday: return "Priorities today"
        case .achievedYesterday: return "Achieved yesterday"
        case .decisionsLastWeek: return "Decisions last week"
        case .findReference: return "Find a reference"
        case .weekSummary: return "Summarize this week"
        }
    }

    /// Generic phrasing with NO hardcoded client names.
    var sampleQuestion: String {
        switch self {
        case .annualGoals: return "What are my goals this year?"
        case .goalsNeedingAttention: return "Which goals need attention?"
        case .prioritiesToday: return "What are my priorities today?"
        case .achievedYesterday: return "What did I achieve yesterday?"
        case .decisionsLastWeek: return "What decisions did I make last week?"
        case .findReference: return ""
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
    /// Explicit flag so widened searches ("Search all years" / "Search all dates")
    /// NEVER silently fall back to the default year or week.
    var allDates: Bool = false
    var subject: String?
    var includeArchived: Bool = false

    static func preset(
        _ intent: AskIntent,
        today: LocalDay,
        calendar: PlanningCalendar = .shared
    ) -> AskQuery {
        switch intent {
        case .annualGoals:
            return AskQuery(intent: intent, period: calendar.yearRange(containing: today), allDates: false, subject: nil, includeArchived: false)
        case .goalsNeedingAttention:
            return AskQuery(intent: intent, period: nil, allDates: true, subject: nil, includeArchived: false)
        case .prioritiesToday:
            return AskQuery(intent: intent, period: DateRange(start: today, end: today), allDates: false, subject: nil, includeArchived: false)
        case .achievedYesterday:
            let y = calendar.addingDays(-1, to: today)
            return AskQuery(intent: intent, period: DateRange(start: y, end: y), allDates: false, subject: nil, includeArchived: false)
        case .decisionsLastWeek:
            let thisMonday = calendar.weekRange(containing: today).start
            let lastMonday = calendar.addingDays(-7, to: thisMonday)
            return AskQuery(intent: intent, period: calendar.weekRange(containing: lastMonday), allDates: false, subject: nil, includeArchived: false)
        case .findReference:
            return AskQuery(intent: intent, period: nil, allDates: true, subject: nil, includeArchived: false)
        case .weekSummary:
            return AskQuery(intent: intent, period: calendar.weekRange(containing: today), allDates: false, subject: nil, includeArchived: false)
        }
    }
}

struct AskWidenOption: Identifiable, Equatable, Sendable {
    let id: String
    let label: String
    let systemImage: String
    let query: AskQuery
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
    let isException: Bool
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

/// Single authoritative bundle ensuring excerpt text and allowed citation IDs
/// ALWAYS originate from the exact same selected records.
struct AskExcerptBundle: Equatable, Sendable {
    let selectedItems: [AskSourceItem]
    let totalCount: Int
    let allowedIDs: Set<String>
    let payload: String
    let numberMap: [String: Int] // stableID -> 1-based citation index
}

struct AskAnswer: Equatable, Sendable {
    /// Exact trimmed string submitted in the question composer (used strictly for dirty comparison).
    let rawSubmittedInput: String
    let query: AskQuery
    let headline: String
    let periodLabel: String
    /// Concise scope line derived strictly from the resolved `query` (e.g. "Medco · 2026-12-07 – 2026-12-13 · WIB").
    let displayScopeSummary: String
    /// Canonical prompt derived strictly from the resolved `query` for optional on-device summarization.
    let canonicalSummaryPrompt: String
    /// True when the user modified filters after submitting the original question.
    let isFilterModified: Bool
    let summary: String
    let caveat: String?
    let sections: [AskAnswerSection]
    let hasPendingDraftWarning: Bool
    let widenOptions: [AskWidenOption]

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

    func excerptBundle(maxItems: Int = 18) -> AskExcerptBundle {
        let all = allSources
        let selected = Array(all.prefix(maxItems))
        var allowed = Set<String>()
        var numberMap: [String: Int] = [:]
        var lines: [String] = []
        lines.reserveCapacity(selected.count)
        for (idx, item) in selected.enumerated() {
            allowed.insert(item.id)
            numberMap[item.id] = idx + 1
            let dayText = item.day.map { " [\($0.stringValue)]" } ?? ""
            lines.append("[\(item.id)] (\(item.badge))\(dayText) \(item.title) — \(item.detail)")
        }
        return AskExcerptBundle(
            selectedItems: selected,
            totalCount: all.count,
            allowedIDs: allowed,
            payload: lines.joined(separator: "\n"),
            numberMap: numberMap
        )
    }

    static func canonicalPrompt(for query: AskQuery, periodLabel: String) -> String {
        var parts: [String] = ["Summarize \(query.intent.buttonTitle.lowercased())"]
        if let s = query.subject?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
            parts.append("for subject \"\(s)\"")
        }
        parts.append("covering period \(periodLabel)")
        if query.includeArchived {
            parts.append("(including archived goals)")
        }
        return parts.joined(separator: " ") + "."
    }

    static func scopeSummary(for query: AskQuery, periodLabel: String) -> String {
        var parts: [String] = []
        if let s = query.subject?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
            parts.append(s)
        }
        parts.append(periodLabel)
        if query.includeArchived {
            parts.append("Incl. archived")
        }
        return parts.joined(separator: " · ")
    }
}

enum AskParseResult: Equatable, Sendable {
    case resolved(AskQuery)
    case clarify(message: String, choices: [AskQuery])
}

// MARK: - Hybrid On-Device Query Interpretation (Structured & Validated in Swift)

enum AskSymbolicPeriod: String, CaseIterable, Codable, Sendable {
    case today
    case yesterday
    case thisWeek = "this_week"
    case lastWeek = "last_week"
    case thisMonth = "this_month"
    case lastMonth = "last_month"
    case thisQuarter = "this_quarter"
    case lastQuarter = "last_quarter"
    case thisYear = "this_year"
    case lastYear = "last_year"
    case allDates = "all_dates"
}

struct AskSymbolicProposal: Equatable, Codable, Sendable {
    var intent: String
    var period: String?
    var subject: String?
    var includeArchived: Bool?
}

protocol AskQueryInterpreting: Sendable {
    func interpret(_ question: String) async throws -> AskSymbolicProposal
}

enum AskInterpreterValidator {
    /// Validates an untrusted model proposal strictly in Swift before any vault read happens.
    /// - Rejects unknown intents or symbolic periods.
    /// - Requires any proposed subject to appear as real evidence in the original question.
    /// - Resolves relative symbolic periods strictly via `PlanningCalendar` (`Asia/Jakarta`).
    static func validate(
        proposal: AskSymbolicProposal,
        originalQuestion: String,
        today: LocalDay,
        calendar: PlanningCalendar = .shared
    ) -> AskQuery? {
        guard let intent = AskIntent(rawValue: proposal.intent) else { return nil }

        // Subject evidence guard: model can never invent a client name not present in user text.
        let validatedSubject: String?
        if let rawSubj = proposal.subject?.trimmingCharacters(in: .whitespacesAndNewlines), !rawSubj.isEmpty {
            let normQ = originalQuestion.lowercased().replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " ")
            let normS = rawSubj.lowercased().replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " ")
            guard normQ.contains(normS) else { return nil }
            validatedSubject = rawSubj
        } else {
            validatedSubject = nil
        }

        var query = AskQuery.preset(intent, today: today, calendar: calendar)
        query.subject = validatedSubject
        query.includeArchived = proposal.includeArchived ?? false

        if let periodRaw = proposal.period?.trimmingCharacters(in: .whitespacesAndNewlines), !periodRaw.isEmpty {
            guard let symbolic = AskSymbolicPeriod(rawValue: periodRaw) else { return nil }
            let resolved = resolveSymbolicPeriod(symbolic, today: today, calendar: calendar)
            query.period = resolved.range
            query.allDates = resolved.allDates
        }
        return query
    }

    static func resolveSymbolicPeriod(
        _ symbolic: AskSymbolicPeriod,
        today: LocalDay,
        calendar: PlanningCalendar = .shared
    ) -> (range: DateRange?, allDates: Bool) {
        switch symbolic {
        case .today:
            return (DateRange(start: today, end: today), false)
        case .yesterday:
            let y = calendar.addingDays(-1, to: today)
            return (DateRange(start: y, end: y), false)
        case .thisWeek:
            return (calendar.weekRange(containing: today), false)
        case .lastWeek:
            let mon = calendar.weekRange(containing: today).start
            return (calendar.weekRange(containing: calendar.addingDays(-7, to: mon)), false)
        case .thisMonth:
            return (calendar.monthRange(containing: today), false)
        case .lastMonth:
            let y = today.month == 1 ? today.year - 1 : today.year
            let m = today.month == 1 ? 12 : today.month - 1
            return (calendar.monthRange(containing: LocalDay(year: y, month: m, day: 1)), false)
        case .thisQuarter:
            return (calendar.quarterRange(containing: today), false)
        case .lastQuarter:
            let thisQ = calendar.quarterRange(containing: today).start
            let prevDay = calendar.addingDays(-1, to: thisQ)
            return (calendar.quarterRange(containing: prevDay), false)
        case .thisYear:
            return (calendar.yearRange(containing: today), false)
        case .lastYear:
            return (calendar.yearRange(containing: LocalDay(year: today.year - 1, month: 1, day: 1)), false)
        case .allDates:
            return (nil, true)
        }
    }
}

// MARK: - Parser (Whole-Word Matching, Singular & Plural, Follow-Ups)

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
                message: "Choose a question below, or ask about your goals, priorities, achievements, decisions, or references.",
                choices: AskIntent.allCases.map { AskQuery.preset($0, today: today, calendar: calendar) }
            )
        }

        let lower = trimmed.lowercased()
        let includeArchived = matchesWord(lower, anyOf: ["archived"])

        // Follow-up narrowing when an Ask panel query is already open (e.g. "Which of those relate to Medco?")
        if let ctx = currentContext,
           (matchesPhrase(lower, prefix: "which of those") ||
            matchesPhrase(lower, prefix: "only ") ||
            matchesPhrase(lower, prefix: "filter ") ||
            matchesPhrase(lower, prefix: "about ")) {
            if let subject = extractSubject(from: trimmed) {
                var narrowed = ctx
                narrowed.subject = subject
                return .resolved(narrowed)
            }
        }

        // Check for unrecognized temporal expressions before applying any default range.
        if let unsupportedPeriod = detectUnsupportedPeriodPhrase(lower) {
            let baseIntent = detectIntent(lower: lower) ?? .decisionsLastWeek
            let subject = extractSubject(from: trimmed)
            var thisMonth = AskQuery.preset(baseIntent, today: today, calendar: calendar)
            let tm = AskInterpreterValidator.resolveSymbolicPeriod(.thisMonth, today: today, calendar: calendar)
            thisMonth.period = tm.range; thisMonth.allDates = tm.allDates; thisMonth.subject = subject
            var lastMonth = AskQuery.preset(baseIntent, today: today, calendar: calendar)
            let lm = AskInterpreterValidator.resolveSymbolicPeriod(.lastMonth, today: today, calendar: calendar)
            lastMonth.period = lm.range; lastMonth.allDates = lm.allDates; lastMonth.subject = subject
            var allDates = AskQuery.preset(baseIntent, today: today, calendar: calendar)
            allDates.period = nil; allDates.allDates = true; allDates.subject = subject
            return .clarify(
                message: "I’m not sure which dates “\(unsupportedPeriod)” covers. Pick a period:",
                choices: [lastMonth, thisMonth, allDates]
            )
        }

        let periodOverride = extractPeriod(from: lower, today: today, calendar: calendar)
        let subject = extractSubject(from: trimmed)

        // Whole-word intent matching (prevents substrings like "on" inside "decision")
        if let detected = detectIntent(lower: lower) {
            var q = AskQuery.preset(detected, today: today, calendar: calendar)
            if let periodOverride {
                q.period = periodOverride.range
                q.allDates = periodOverride.allDates
            }
            if detected == .findReference {
                q.subject = subject ?? stripLeadingFindVerb(trimmed)
            } else {
                q.subject = subject
            }
            q.includeArchived = includeArchived

            // If a possible client/subject wasn't extracted cleanly in an active-voice question
            // (never silently discard a possible subject filter!), clarify first.
            if q.subject == nil, let candidate = detectPossibleUnresolvedSubject(in: trimmed, intent: detected) {
                var narrowed = q; narrowed.subject = candidate
                return .clarify(
                    message: "Did you mean “\(candidate)” only, or all records?",
                    choices: [narrowed, q]
                )
            }
            return .resolved(q)
        }

        // Ambiguous short phrase (e.g. a client name alone) -> ask for clarification, preserving subject & period
        let topic = cleanStandaloneSubject(trimmed) ?? trimmed
        var decisionsChoice = AskQuery.preset(.decisionsLastWeek, today: today, calendar: calendar)
        decisionsChoice.subject = topic
        if let periodOverride {
            decisionsChoice.period = periodOverride.range
            decisionsChoice.allDates = periodOverride.allDates
        }
        var refChoice = AskQuery.preset(.findReference, today: today, calendar: calendar)
        refChoice.subject = topic
        var weekChoice = AskQuery.preset(.weekSummary, today: today, calendar: calendar)
        weekChoice.subject = topic
        if let periodOverride {
            weekChoice.period = periodOverride.range
            weekChoice.allDates = periodOverride.allDates
        }

        return .clarify(
            message: "What would you like to know about “\(topic)”?",
            choices: [decisionsChoice, refChoice, weekChoice]
        )
    }

    private static func detectIntent(lower: String) -> AskIntent? {
        if matchesPhrase(lower, contains: "need attention") ||
            matchesPhrase(lower, contains: "needs attention") ||
            matchesWord(lower, anyOf: ["neglected", "inactive"]) ||
            matchesPhrase(lower, contains: "stale goal") {
            return .goalsNeedingAttention
        }
        if matchesWord(lower, anyOf: ["decision", "decisions", "decide", "decided"]) {
            return .decisionsLastWeek
        }
        if matchesWord(lower, anyOf: ["priority", "priorities"]) ||
            matchesPhrase(lower, contains: "what matters") ||
            matchesPhrase(lower, contains: "focus today") {
            return .prioritiesToday
        }
        if matchesWord(lower, anyOf: ["achieve", "achieved", "achievement", "achievements", "accomplish", "accomplished"]) ||
            matchesPhrase(lower, contains: "did i finish") ||
            matchesPhrase(lower, contains: "done yesterday") ||
            matchesPhrase(lower, contains: "completed yesterday") {
            return .achievedYesterday
        }
        if matchesWord(lower, anyOf: ["summarize", "summary"]) ||
            matchesPhrase(lower, contains: "my week") ||
            matchesPhrase(lower, contains: "my month") ||
            matchesPhrase(lower, contains: "my quarter") ||
            (matchesPhrase(lower, contains: "this week") && !matchesWord(lower, anyOf: ["goal", "goals"])) {
            return .weekSummary
        }
        if matchesWord(lower, anyOf: ["find", "locate", "contract", "contracts", "gsa", "pricing", "reference", "references", "playbook", "document", "documents", "file", "files"]) ||
            matchesPhrase(lower, contains: "knowledge base") {
            return .findReference
        }
        if matchesWord(lower, anyOf: ["goal", "goals"]) {
            return .annualGoals
        }
        return nil
    }

    private static func detectUnsupportedPeriodPhrase(_ lower: String) -> String? {
        let unsupported = [
            #"\b(?:last|this|next)\s+(?:spring|summer|autumn|fall|winter|monday|tuesday|wednesday|thursday|friday|saturday|sunday)\b"#,
            #"\b(?:two|three|four|five|\d+)\s+(?:days?|weeks?|months?)\s+ago\b"#,
            #"\bnext\s+(?:week|month|quarter|year)\b"#,
            #"\bq[5-9]\b"#
        ]
        for pattern in unsupported {
            if let range = lower.range(of: pattern, options: .regularExpression) {
                return String(lower[range])
            }
        }
        return nil
    }

    private static func detectPossibleUnresolvedSubject(in text: String, intent: AskIntent) -> String? {
        // Active-voice question: e.g. "What did Medco decide last week?"
        let activePatterns = [
            #"(?i)\bdid\s+([A-Za-z0-9][A-Za-z0-9\s&\.-]{1,40}?)\s+(?:decide|achieve|accomplish|finish|prioritize)\b"#,
            #"(?i)\b([A-Za-z0-9][A-Za-z0-9&\.-]{1,30})(?:'s|’s)\s+(?:decisions?|priorities?|goals?|achievements?|summary)\b"#
        ]
        let pronouns: Set<String> = ["i", "we", "you", "they", "he", "she", "it", "my", "our", "me", "us", "that", "this", "yesterday", "today"]
        for pattern in activePatterns {
            if let regex = try? NSRegularExpression(pattern: pattern),
               let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
               match.numberOfRanges > 1,
               let range = Range(match.range(at: 1), in: text) {
                let candidate = text[range].trimmingCharacters(in: .whitespacesAndNewlines)
                if !candidate.isEmpty && !pronouns.contains(candidate.lowercased()) {
                    return candidate
                }
            }
        }
        return nil
    }

    private struct PeriodMatch {
        let range: DateRange?
        let allDates: Bool
    }

    private static func extractPeriod(from lower: String, today: LocalDay, calendar: PlanningCalendar) -> PeriodMatch? {
        if matchesPhrase(lower, contains: "all years") || matchesPhrase(lower, contains: "all dates") || matchesWord(lower, anyOf: ["ever"]) {
            return PeriodMatch(range: nil, allDates: true)
        }
        if matchesWord(lower, anyOf: ["yesterday"]) {
            let y = calendar.addingDays(-1, to: today)
            return PeriodMatch(range: DateRange(start: y, end: y), allDates: false)
        }
        if matchesWord(lower, anyOf: ["today"]) {
            return PeriodMatch(range: DateRange(start: today, end: today), allDates: false)
        }
        if matchesPhrase(lower, contains: "last week") || matchesPhrase(lower, contains: "previous week") {
            let r = AskInterpreterValidator.resolveSymbolicPeriod(.lastWeek, today: today, calendar: calendar)
            return PeriodMatch(range: r.range, allDates: r.allDates)
        }
        if matchesPhrase(lower, contains: "this week") {
            return PeriodMatch(range: calendar.weekRange(containing: today), allDates: false)
        }
        if matchesPhrase(lower, contains: "last month") || matchesPhrase(lower, contains: "previous month") {
            let r = AskInterpreterValidator.resolveSymbolicPeriod(.lastMonth, today: today, calendar: calendar)
            return PeriodMatch(range: r.range, allDates: r.allDates)
        }
        if matchesPhrase(lower, contains: "this month") {
            return PeriodMatch(range: calendar.monthRange(containing: today), allDates: false)
        }
        if matchesPhrase(lower, contains: "last quarter") || matchesPhrase(lower, contains: "previous quarter") {
            let r = AskInterpreterValidator.resolveSymbolicPeriod(.lastQuarter, today: today, calendar: calendar)
            return PeriodMatch(range: r.range, allDates: r.allDates)
        }
        if matchesPhrase(lower, contains: "this quarter") {
            return PeriodMatch(range: calendar.quarterRange(containing: today), allDates: false)
        }
        if matchesPhrase(lower, contains: "last year") {
            return PeriodMatch(range: calendar.yearRange(containing: LocalDay(year: today.year - 1, month: 1, day: 1)), allDates: false)
        }
        if matchesPhrase(lower, contains: "this year") {
            return PeriodMatch(range: calendar.yearRange(containing: today), allDates: false)
        }
        if let regex = try? NSRegularExpression(pattern: #"\b(20\d{2})\b"#),
           let match = regex.firstMatch(in: lower, range: NSRange(lower.startIndex..., in: lower)),
           let r = Range(match.range(at: 1), in: lower),
           let year = Int(lower[r]) {
            return PeriodMatch(range: calendar.yearRange(containing: LocalDay(year: year, month: 1, day: 1)), allDates: false)
        }
        return nil
    }

    private static func extractSubject(from text: String) -> String? {
        // Active-voice subject first: e.g. "What did Medco decide last week?"
        let activePatterns = [
            #"(?i)\bdid\s+([A-Za-z0-9][A-Za-z0-9\s&\.-]{1,40}?)\s+(?:decide|achieve|accomplish|finish|prioritize)\b"#,
            #"(?i)\b(?:about|regarding|relate to|related to|relates to|for|on)\s+(?:the\s+|my\s+)?(.+?)(?:\s+(?:last week|previous week|this week|last month|previous month|this month|last quarter|previous quarter|this quarter|yesterday|today|this year|last year|in 20\d{2}|all years|all dates))?[\?\.\!]*$"#,
            #"(?i)\b(?:find|locate|search for)\s+(?:my\s+|the\s+)?(.+?)[\?\.\!]*$"#,
            #"(?i)\b(?:only|filter)\s+(?:by\s+|to\s+)?(.+?)[\?\.\!]*$"#
        ]
        let stopwords: Set<String> = [
            "i", "we", "you", "they", "he", "she", "our", "us",
            "me", "my", "this", "that", "these", "those", "them", "it",
            "today", "yesterday", "week", "month", "quarter", "year", "archived", "attention",
            "goals", "goal", "priorities", "priority", "decisions", "decision",
            "reference", "references", "a reference", "work", "all"
        ]
        for pattern in activePatterns {
            if let regex = try? NSRegularExpression(pattern: pattern),
               let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
               match.numberOfRanges > 1,
               let range = Range(match.range(at: 1), in: text) {
                let candidate = text[range]
                    .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
                let lower = candidate.lowercased()
                if !candidate.isEmpty && !stopwords.contains(lower) {
                    return candidate
                }
            }
        }
        return nil
    }

    private static func stripLeadingFindVerb(_ text: String) -> String? {
        let stripped = text
            .replacingOccurrences(of: #"(?i)^(find|locate|search for)\s+(my\s+|the\s+)?"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
        let generic: Set<String> = ["", "a reference", "reference", "references", "contract", "contracts", "file", "files", "document", "documents"]
        return generic.contains(stripped.lowercased()) ? nil : stripped
    }

    private static func cleanStandaloneSubject(_ text: String) -> String? {
        let stripped = text.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
        return stripped.isEmpty ? nil : stripped
    }

    private static func matchesWord(_ lower: String, anyOf words: [String]) -> Bool {
        for word in words {
            if lower.range(of: "\\b\(NSRegularExpression.escapedPattern(for: word))\\b", options: .regularExpression) != nil {
                return true
            }
        }
        return false
    }

    private static func matchesPhrase(_ lower: String, contains phrase: String) -> Bool {
        lower.range(of: "\\b\(NSRegularExpression.escapedPattern(for: phrase))\\b", options: .regularExpression) != nil
    }

    private static func matchesPhrase(_ lower: String, prefix: String) -> Bool {
        lower.hasPrefix(prefix)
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
        rawSubmittedInput: String? = nil,
        isFilterModified: Bool = false,
        input: SnapshotInput,
        calendar: PlanningCalendar = .shared
    ) -> AskAnswer {
        let raw = (rawSubmittedInput ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        switch query.intent {
        case .annualGoals:
            return answerAnnualGoals(query: query, rawSubmittedInput: raw, isFilterModified: isFilterModified, input: input, calendar: calendar)
        case .goalsNeedingAttention:
            return answerGoalsNeedingAttention(query: query, rawSubmittedInput: raw, isFilterModified: isFilterModified, input: input, calendar: calendar)
        case .prioritiesToday:
            return answerPriorities(query: query, rawSubmittedInput: raw, isFilterModified: isFilterModified, input: input, calendar: calendar)
        case .achievedYesterday:
            return answerAchieved(query: query, rawSubmittedInput: raw, isFilterModified: isFilterModified, input: input, calendar: calendar)
        case .decisionsLastWeek:
            return answerDecisions(query: query, rawSubmittedInput: raw, isFilterModified: isFilterModified, input: input, calendar: calendar)
        case .findReference:
            return answerFindReference(query: query, rawSubmittedInput: raw, isFilterModified: isFilterModified, input: input)
        case .weekSummary:
            return answerPeriodSummary(query: query, rawSubmittedInput: raw, isFilterModified: isFilterModified, input: input, calendar: calendar)
        }
    }

    // 1. Annual Goals (honors allDates = true!)
    private static func answerAnnualGoals(query: AskQuery, rawSubmittedInput: String, isFilterModified: Bool, input: SnapshotInput, calendar: PlanningCalendar) -> AskAnswer {
        let effectiveRange: DateRange? = query.allDates ? nil : (query.period ?? calendar.yearRange(containing: input.today))
        let matching = input.goals.filter { goal in
            guard goal.level == .year else { return false }
            if !query.includeArchived && goal.isArchived { return false }
            if let range = effectiveRange, let gRange = goal.dateRange, !gRange.overlaps(range) { return false }
            return matchesSubject(query.subject, texts: [goal.title, goal.purpose, goal.successCriterion])
        }
        .sorted { ($0.periodStart ?? input.today, $0.title) < ($1.periodStart ?? input.today, $1.title) }

        let items = matching.map { goal -> AskSourceItem in
            let snap = input.progressSnapshots[goal.id]
            let archivedLabel = goal.isArchived ? " · Archived" : ""
            return AskSourceItem(
                target: .goal(goal.id),
                badge: goal.isArchived ? "Archived" : goal.state.displayName,
                isException: goal.state == .paused || snap?.needsAttention == true,
                title: goal.title,
                detail: "\(goal.periodLabel) · \(snap?.displayText ?? "0%")\(archivedLabel)",
                day: goal.periodStart
            )
        }

        let periodText = effectiveRange.map { periodDisplay($0, calendar: calendar) } ?? "All years"
        let summary = items.isEmpty
            ? noMatchSummary(kind: "annual goals", subject: query.subject, periodText: periodText)
            : "\(items.count) annual goal\(items.count == 1 ? "" : "s")"

        var widen: [AskWidenOption] = []
        if !query.includeArchived {
            var q = query; q.includeArchived = true
            widen.append(AskWidenOption(id: "include-archived", label: "Include archived", systemImage: "archivebox", query: q))
        }
        if effectiveRange != nil {
            var q = query; q.period = nil; q.allDates = true
            widen.append(AskWidenOption(id: "all-years", label: "Search all years", systemImage: "calendar", query: q))
        }
        if let s = query.subject, !s.isEmpty {
            var q = query; q.subject = nil
            widen.append(AskWidenOption(id: "clear-subject", label: "Remove filter “\(s)”", systemImage: "xmark.circle", query: q))
        }

        return AskAnswer(
            rawSubmittedInput: rawSubmittedInput,
            query: query,
            headline: effectiveRange == nil ? "Annual Goals (All Years)" : "Annual Goals",
            periodLabel: periodText,
            displayScopeSummary: AskAnswer.scopeSummary(for: query, periodLabel: periodText),
            canonicalSummaryPrompt: AskAnswer.canonicalPrompt(for: query, periodLabel: periodText),
            isFilterModified: isFilterModified,
            summary: summary,
            caveat: query.includeArchived ? "Includes archived goals." : "Archived goals are hidden unless enabled.",
            sections: items.isEmpty ? [] : [AskAnswerSection(id: "annual", title: "Goals", note: nil, items: items)],
            hasPendingDraftWarning: false,
            widenOptions: items.isEmpty ? widen : []
        )
    }

    // 2. Goals Needing Attention (7-day inactivity rule)
    private static func answerGoalsNeedingAttention(query: AskQuery, rawSubmittedInput: String, isFilterModified: Bool, input: SnapshotInput, calendar: PlanningCalendar) -> AskAnswer {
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
                isException: true,
                title: goal.title,
                detail: "\(goal.level.displayName) · Last activity \(lastDay.stringValue) (\(days) days ago)",
                day: lastDay
            )
        }

        let periodText = "As of \(input.today.stringValue) · WIB"
        let summary = items.isEmpty
            ? noMatchSummary(kind: "inactive goals", subject: query.subject, periodText: "7+ days without activity")
            : "\(items.count) goal\(items.count == 1 ? "" : "s") inactive 7+ days"

        var widen: [AskWidenOption] = []
        if let s = query.subject, !s.isEmpty {
            var q = query; q.subject = nil
            widen.append(AskWidenOption(id: "clear-subject", label: "Remove filter “\(s)”", systemImage: "xmark.circle", query: q))
        }

        return AskAnswer(
            rawSubmittedInput: rawSubmittedInput,
            query: query,
            headline: "Goals Needing Attention",
            periodLabel: periodText,
            displayScopeSummary: AskAnswer.scopeSummary(for: query, periodLabel: periodText),
            canonicalSummaryPrompt: AskAnswer.canonicalPrompt(for: query, periodLabel: periodText),
            isFilterModified: isFilterModified,
            summary: summary,
            caveat: "Inactivity alone does not mean a goal is behind schedule. It checks linked entries, task completions, and progress updates in the goal’s subtree.",
            sections: items.isEmpty ? [] : [AskAnswerSection(id: "attention", title: "Inactive Goals", note: nil, items: items)],
            hasPendingDraftWarning: input.hasPendingMorningDrafts || input.hasPendingJournalDrafts,
            widenOptions: items.isEmpty ? widen : []
        )
    }

    // 3. Priorities (Honors full DateRange — e.g. Wednesday inside "this week"!)
    private static func answerPriorities(query: AskQuery, rawSubmittedInput: String, isFilterModified: Bool, input: SnapshotInput, calendar: PlanningCalendar) -> AskAnswer {
        let effectiveRange: DateRange? = query.allDates ? nil : (query.period ?? DateRange(start: input.today, end: input.today))
        let openPriorities = input.tasks.filter { task in
            guard task.state == .open && !task.isSkipped && task.isPriority else { return false }
            if let range = effectiveRange {
                guard let planned = task.plannedDay, range.contains(planned) else { return false }
            }
            return matchesSubject(query.subject, texts: [task.title, task.details])
        }
        .sorted {
            let d1 = $0.plannedDay ?? LocalDay(year: 9999, month: 12, day: 31)
            let d2 = $1.plannedDay ?? LocalDay(year: 9999, month: 12, day: 31)
            if d1 != d2 { return d1 < d2 }
            return ($0.startMinutes ?? 9999) < ($1.startMinutes ?? 9999)
        }

        let overdue = input.tasks.filter { task in
            SchedulingLogic.isOverdue(task, today: input.today) &&
            !openPriorities.contains(where: { $0.id == task.id }) &&
            matchesSubject(query.subject, texts: [task.title, task.details])
        }
        .sorted { ($0.dueDay ?? input.today) < ($1.dueDay ?? input.today) }

        let periodText = effectiveRange.map { periodDisplay($0, calendar: calendar) } ?? "All dates"
        let isSingleToday = effectiveRange.map { $0.start == input.today && $0.end == input.today } ?? false
        let sectionTitle = isSingleToday ? "Today’s Open Priorities" : "Open Priorities"

        var sections: [AskAnswerSection] = []
        if !openPriorities.isEmpty {
            sections.append(AskAnswerSection(
                id: "priorities",
                title: sectionTitle,
                note: nil,
                items: openPriorities.map { taskItem($0, today: input.today) }
            ))
        }
        if !overdue.isEmpty {
            sections.append(AskAnswerSection(
                id: "overdue",
                title: "Overdue Tasks",
                note: "Shown separately so deadline urgency stays distinct from chosen priorities.",
                items: overdue.map { taskItem($0, today: input.today) }
            ))
        }

        let summary: String
        if openPriorities.isEmpty && overdue.isEmpty {
            summary = noMatchSummary(kind: "open priorities or overdue tasks", subject: query.subject, periodText: periodText)
        } else {
            summary = "\(openPriorities.count) open priorit\(openPriorities.count == 1 ? "y" : "ies") · \(overdue.count) overdue"
        }

        var widen: [AskWidenOption] = []
        if let range = effectiveRange, range.start == range.end {
            var q = query; q.period = calendar.weekRange(containing: range.start); q.allDates = false
            widen.append(AskWidenOption(id: "full-week", label: "Show full week", systemImage: "calendar", query: q))
        }
        if effectiveRange != nil {
            var q = query; q.period = nil; q.allDates = true
            widen.append(AskWidenOption(id: "all-dates", label: "Search all dates", systemImage: "calendar.badge.clock", query: q))
        }
        if let s = query.subject, !s.isEmpty {
            var q = query; q.subject = nil
            widen.append(AskWidenOption(id: "clear-subject", label: "Remove filter “\(s)”", systemImage: "xmark.circle", query: q))
        }

        return AskAnswer(
            rawSubmittedInput: rawSubmittedInput,
            query: query,
            headline: isSingleToday ? "Priorities Today" : "Priorities",
            periodLabel: periodText,
            displayScopeSummary: AskAnswer.scopeSummary(for: query, periodLabel: periodText),
            canonicalSummaryPrompt: AskAnswer.canonicalPrompt(for: query, periodLabel: periodText),
            isFilterModified: isFilterModified,
            summary: summary,
            caveat: nil,
            sections: sections,
            hasPendingDraftWarning: input.hasPendingMorningDrafts,
            widenOptions: sections.isEmpty ? widen : []
        )
    }

    // 4. Achievements (Morning "Yesterday" reflection kept separate!)
    private static func answerAchieved(query: AskQuery, rawSubmittedInput: String, isFilterModified: Bool, input: SnapshotInput, calendar: PlanningCalendar) -> AskAnswer {
        let effectiveRange: DateRange? = query.allDates ? nil : (query.period ?? {
            let y = calendar.addingDays(-1, to: input.today)
            return DateRange(start: y, end: y)
        }())

        let completedTasks = input.tasks.filter { task in
            guard task.state == .done && !task.isSkipped else { return false }
            if let range = effectiveRange {
                guard task.completedAt.map({ range.contains(calendar.localDay(from: $0)) }) == true else { return false }
            }
            return matchesSubject(query.subject, texts: [task.title, task.details])
        }
        .sorted { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) }

        let achievements = input.entries.filter { entry in
            guard entry.type == .achievement else { return false }
            if let range = effectiveRange, !range.contains(entry.localDay) { return false }
            return matchesSubject(query.subject, texts: [entry.body])
        }

        let morningYesterday: [Entry]
        if let range = effectiveRange {
            let reflectionDay = calendar.addingDays(1, to: range.end)
            morningYesterday = input.entries.filter { entry in
                entry.type == .morningAchieved && entry.localDay == reflectionDay &&
                !entry.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                matchesSubject(query.subject, texts: [entry.body])
            }
        } else {
            morningYesterday = []
        }

        var sections: [AskAnswerSection] = []
        if !completedTasks.isEmpty {
            sections.append(AskAnswerSection(
                id: "done-tasks",
                title: "Completed Tasks",
                note: nil,
                items: completedTasks.map { task in
                    let doneDay = task.completedAt.map { calendar.localDay(from: $0) }
                    return AskSourceItem(
                        target: .task(task.id),
                        badge: "Done",
                        isException: false,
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
                title: "Achievement Entries",
                note: nil,
                items: achievements.map { entryItem($0) }
            ))
        }
        if !morningYesterday.isEmpty {
            let rDay = morningYesterday.first?.localDay.stringValue ?? ""
            sections.append(AskAnswerSection(
                id: "morning-yesterday",
                title: "Morning “Yesterday” Reflection (\(rDay))",
                note: "Shown separately to avoid double-counting the completed tasks above.",
                items: morningYesterday.map { entryItem($0) }
            ))
        }

        let periodText = effectiveRange.map { periodDisplay($0, calendar: calendar) } ?? "All dates"
        let summary = sections.isEmpty
            ? noMatchSummary(kind: "completed tasks or achievement notes", subject: query.subject, periodText: periodText)
            : "\(completedTasks.count) completed · \(achievements.count) achievement note\(achievements.count == 1 ? "" : "s")"

        var widen: [AskWidenOption] = []
        if let range = effectiveRange, range.start == range.end {
            var q = query; q.period = calendar.weekRange(containing: range.start); q.allDates = false
            widen.append(AskWidenOption(id: "full-week", label: "Show full week", systemImage: "calendar", query: q))
        }
        if effectiveRange != nil {
            var q = query; q.period = nil; q.allDates = true
            widen.append(AskWidenOption(id: "all-dates", label: "Search all dates", systemImage: "calendar.badge.clock", query: q))
        }
        if let s = query.subject, !s.isEmpty {
            var q = query; q.subject = nil
            widen.append(AskWidenOption(id: "clear-subject", label: "Remove filter “\(s)”", systemImage: "xmark.circle", query: q))
        }

        return AskAnswer(
            rawSubmittedInput: rawSubmittedInput,
            query: query,
            headline: "Achievements",
            periodLabel: periodText,
            displayScopeSummary: AskAnswer.scopeSummary(for: query, periodLabel: periodText),
            canonicalSummaryPrompt: AskAnswer.canonicalPrompt(for: query, periodLabel: periodText),
            isFilterModified: isFilterModified,
            summary: summary,
            caveat: nil,
            sections: sections,
            hasPendingDraftWarning: input.hasPendingMorningDrafts || input.hasPendingJournalDrafts,
            widenOptions: sections.isEmpty ? widen : []
        )
    }

    // 5. Decisions (Full-set exact count, deduplicated references & goals)
    private static func answerDecisions(query: AskQuery, rawSubmittedInput: String, isFilterModified: Bool, input: SnapshotInput, calendar: PlanningCalendar) -> AskAnswer {
        let effectiveRange: DateRange? = query.allDates ? nil : query.period
        let matching = input.entries.filter { entry in
            guard entry.type == .decision else { return false }
            if let range = effectiveRange, !range.contains(entry.localDay) { return false }
            return matchesEntry(entry, subject: query.subject, input: input)
        }
        .sorted { ($0.localDay, $0.updatedAt) > ($1.localDay, $1.updatedAt) }

        let items = matching.map { entryItem($0) }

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
                            isException: false,
                            title: note.title,
                            detail: "Related reference",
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
                        isException: false,
                        title: goal.title,
                        detail: "\(goal.periodLabel) · \(input.progressSnapshots[gid]?.displayText ?? "0%")",
                        day: goal.periodStart
                    ))
                }
            }
        }

        var sections: [AskAnswerSection] = []
        if !items.isEmpty {
            sections.append(AskAnswerSection(id: "decisions", title: "Decisions", note: nil, items: items))
        }
        if !relatedRefs.isEmpty {
            sections.append(AskAnswerSection(
                id: "related-refs",
                title: "Related References",
                note: "References provide context only and do not imply approval.",
                items: relatedRefs
            ))
        }
        if !relatedGoals.isEmpty {
            sections.append(AskAnswerSection(id: "linked-goals", title: "Linked Goals", note: nil, items: relatedGoals))
        }

        let periodText = effectiveRange.map { periodDisplay($0, calendar: calendar) } ?? "All dates"
        let summary = items.isEmpty
            ? noMatchSummary(kind: "saved decisions", subject: query.subject, periodText: periodText)
            : "\(items.count) decision\(items.count == 1 ? "" : "s")"

        var widen: [AskWidenOption] = []
        if let range = effectiveRange {
            let prevStart = calendar.addingDays(-7, to: range.start)
            let prevRange = calendar.weekRange(containing: prevStart)
            if prevRange != range {
                var q = query; q.period = prevRange; q.allDates = false
                widen.append(AskWidenOption(id: "prev-week", label: "Show previous week", systemImage: "chevron.left", query: q))
            }
            var allQ = query; allQ.period = nil; allQ.allDates = true
            widen.append(AskWidenOption(id: "all-dates", label: "Search all dates", systemImage: "calendar", query: allQ))
        }
        if let s = query.subject, !s.isEmpty {
            var q = query; q.subject = nil
            widen.append(AskWidenOption(id: "clear-subject", label: "Remove filter “\(s)”", systemImage: "xmark.circle", query: q))
        }

        return AskAnswer(
            rawSubmittedInput: rawSubmittedInput,
            query: query,
            headline: query.subject.map { "Decisions · \($0)" } ?? "Decisions",
            periodLabel: periodText,
            displayScopeSummary: AskAnswer.scopeSummary(for: query, periodLabel: periodText),
            canonicalSummaryPrompt: AskAnswer.canonicalPrompt(for: query, periodLabel: periodText),
            isFilterModified: isFilterModified,
            summary: summary,
            caveat: relatedRefs.isEmpty ? nil : "References supply background context; only dated Decision entries confirm decisions.",
            sections: sections,
            hasPendingDraftWarning: input.hasPendingJournalDrafts || input.hasPendingLibraryDrafts,
            widenOptions: items.isEmpty ? widen : []
        )
    }

    // 6. Find Reference & Linked Filenames
    private static func answerFindReference(query: AskQuery, rawSubmittedInput: String, isFilterModified: Bool, input: SnapshotInput) -> AskAnswer {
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
                title: "Knowledge Base References",
                note: matchingRefs.count > 1 ? "Multiple references matched. Choose the one you need." : nil,
                items: matchingRefs.map { note in
                    AskSourceItem(
                        target: .libraryNote(note.id),
                        badge: note.category,
                        isException: false,
                        title: note.title,
                        detail: note.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            ? "Reference note"
                            : String(note.body.replacingOccurrences(of: "\n", with: " ").prefix(110)),
                        day: nil
                    )
                }
            ))
        }
        if !matchingFiles.isEmpty {
            sections.append(AskAnswerSection(
                id: "linked-files",
                title: "Linked Filenames",
                note: "Arah matches filenames and link notes only — it does not read external file contents or infer contract terms.",
                items: matchingFiles.map { file in
                    AskSourceItem(
                        target: .linkedFile(file.id),
                        badge: "File",
                        isException: false,
                        title: file.displayName,
                        detail: file.lastKnownPath,
                        day: nil
                    )
                }
            ))
        }

        let total = matchingRefs.count + matchingFiles.count
        let periodText = "All years · Saved records"
        let summary = total == 0
            ? noMatchSummary(kind: "references or linked files", subject: query.subject, periodText: "all years")
            : "\(matchingRefs.count) reference\(matchingRefs.count == 1 ? "" : "s") · \(matchingFiles.count) linked file\(matchingFiles.count == 1 ? "" : "s")"

        var widen: [AskWidenOption] = []
        if let s = query.subject, !s.isEmpty {
            var q = query; q.subject = nil
            widen.append(AskWidenOption(id: "clear-subject", label: "Show all references", systemImage: "books.vertical", query: q))
        }

        return AskAnswer(
            rawSubmittedInput: rawSubmittedInput,
            query: query,
            headline: query.subject.map { "References · \($0)" } ?? "Knowledge Base References",
            periodLabel: periodText,
            displayScopeSummary: AskAnswer.scopeSummary(for: query, periodLabel: periodText),
            canonicalSummaryPrompt: AskAnswer.canonicalPrompt(for: query, periodLabel: periodText),
            isFilterModified: isFilterModified,
            summary: summary,
            caveat: "Arah does not read external file contents on disk or OneDrive.",
            sections: sections,
            hasPendingDraftWarning: input.hasPendingLibraryDrafts,
            widenOptions: total == 0 ? widen : []
        )
    }

    // 7. Week / Month / Quarter / Year Summary
    //    - Applies subject filter strictly to weeklyReflection & weeklyNextSteps.
    //    - Uses range containment (`range.contains($0.localDay)`) so multi-week summaries
    //      include EVERY weekly review whose Monday falls within the range!
    //      (Crossing weeks are assigned once to the period containing their Monday.)
    private static func answerPeriodSummary(query: AskQuery, rawSubmittedInput: String, isFilterModified: Bool, input: SnapshotInput, calendar: PlanningCalendar) -> AskAnswer {
        let effectiveRange: DateRange? = query.allDates ? nil : (query.period ?? calendar.weekRange(containing: input.today))

        let completed = input.tasks.filter {
            guard $0.state == .done && !$0.isSkipped else { return false }
            if let range = effectiveRange {
                guard $0.completedAt.map({ range.contains(calendar.localDay(from: $0)) }) == true else { return false }
            }
            return matchesSubject(query.subject, texts: [$0.title, $0.details])
        }
        let openCommitments = input.tasks.filter {
            guard $0.state == .open && !$0.isSkipped else { return false }
            if let range = effectiveRange {
                guard $0.plannedDay.map({ range.contains($0) }) == true else { return false }
            }
            return matchesSubject(query.subject, texts: [$0.title, $0.details])
        }
        let decisions = input.entries.filter {
            guard $0.type == .decision else { return false }
            if let range = effectiveRange, !range.contains($0.localDay) { return false }
            return matchesEntry($0, subject: query.subject, input: input)
        }
        let blockers = input.entries.filter {
            guard $0.type == .blocker else { return false }
            if let range = effectiveRange, !range.contains($0.localDay) { return false }
            return matchesEntry($0, subject: query.subject, input: input)
        }
        let reviewEntries = input.entries.filter {
            guard ($0.type == .weeklyReflection || $0.type == .weeklyNextSteps),
                  !($0.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            else { return false }
            if let range = effectiveRange {
                guard range.contains($0.localDay) else { return false }
            }
            return matchesEntry($0, subject: query.subject, input: input)
        }
        .sorted { $0.localDay < $1.localDay }

        var sections: [AskAnswerSection] = []
        if !completed.isEmpty {
            sections.append(AskAnswerSection(id: "wk-done", title: "Completed Tasks", note: nil, items: completed.map { taskItem($0, today: input.today) }))
        }
        if !openCommitments.isEmpty {
            sections.append(AskAnswerSection(id: "wk-open", title: "Open Commitments", note: nil, items: openCommitments.map { taskItem($0, today: input.today) }))
        }
        if !decisions.isEmpty {
            sections.append(AskAnswerSection(id: "wk-decisions", title: "Decisions", note: nil, items: decisions.map { entryItem($0) }))
        }
        if !blockers.isEmpty {
            sections.append(AskAnswerSection(id: "wk-blockers", title: "Blockers", note: nil, items: blockers.map { entryItem($0) }))
        }
        if !reviewEntries.isEmpty {
            sections.append(AskAnswerSection(
                id: "wk-review",
                title: "Saved Weekly Review & Next Steps",
                note: "Weeks crossing a month or year boundary are assigned once to the period containing their Monday.",
                items: reviewEntries.map { entryItem($0) }
            ))
        }

        let periodText = effectiveRange.map { periodDisplay($0, calendar: calendar) } ?? "All dates"
        let summary = sections.isEmpty
            ? noMatchSummary(kind: "records", subject: query.subject, periodText: periodText)
            : "\(completed.count) completed · \(openCommitments.count) open · \(decisions.count) decision\(decisions.count == 1 ? "" : "s") · \(blockers.count) blocker\(blockers.count == 1 ? "" : "s")"

        var widen: [AskWidenOption] = []
        if let range = effectiveRange {
            let prevRange = calendar.weekRange(containing: calendar.addingDays(-7, to: range.start))
            if prevRange != range {
                var q = query; q.period = prevRange; q.allDates = false
                widen.append(AskWidenOption(id: "prev-week", label: "Show previous week", systemImage: "chevron.left", query: q))
            }
            var allQ = query; allQ.period = nil; allQ.allDates = true
            widen.append(AskWidenOption(id: "all-dates", label: "Search all dates", systemImage: "calendar", query: allQ))
        }
        if let s = query.subject, !s.isEmpty {
            var q = query; q.subject = nil
            widen.append(AskWidenOption(id: "clear-subject", label: "Remove filter “\(s)”", systemImage: "xmark.circle", query: q))
        }

        return AskAnswer(
            rawSubmittedInput: rawSubmittedInput,
            query: query,
            headline: query.subject.map { "Summary · \($0)" } ?? (effectiveRange == nil ? "All-Time Summary" : "Summary"),
            periodLabel: periodText,
            displayScopeSummary: AskAnswer.scopeSummary(for: query, periodLabel: periodText),
            canonicalSummaryPrompt: AskAnswer.canonicalPrompt(for: query, periodLabel: periodText),
            isFilterModified: isFilterModified,
            summary: summary,
            caveat: nil,
            sections: sections,
            hasPendingDraftWarning: input.hasPendingMorningDrafts || input.hasPendingJournalDrafts,
            widenOptions: sections.isEmpty ? widen : []
        )
    }

    // MARK: - Helpers

    private static func noMatchSummary(kind: String, subject: String?, periodText: String) -> String {
        if let s = subject?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
            return "No \(kind) matching “\(s)” for \(periodText)."
        }
        return "No \(kind) found for \(periodText)."
    }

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
        if matchesSubject(subject, texts: [entry.body]) { return true }
        for gid in entry.goalIDs {
            if let g = input.goals.first(where: { $0.id == gid }),
               matchesSubject(subject, texts: [g.title]) {
                return true
            }
        }
        if let refs = input.entryReferences[entry.id] {
            for rid in refs {
                if let r = input.libraryNotes.first(where: { $0.id == rid }),
                   matchesSubject(subject, texts: [r.title, r.category]) {
                    return true
                }
            }
        }
        return false
    }

    private static func taskItem(_ task: TaskItem, today: LocalDay) -> AskSourceItem {
        let isOverdue = SchedulingLogic.isOverdue(task, today: today)
        let badge: String
        if task.state == .done {
            badge = "Done"
        } else if isOverdue {
            badge = "Overdue"
        } else if task.isPriority {
            badge = "Priority"
        } else {
            badge = "Open"
        }
        var parts: [String] = []
        if let p = task.plannedDay { parts.append(p.stringValue) }
        if let d = task.dueDay { parts.append("Due \(d.stringValue)") }
        if let t = task.timeLabel { parts.append(t) }
        return AskSourceItem(
            target: .task(task.id),
            badge: badge,
            isException: isOverdue,
            title: task.title,
            detail: parts.isEmpty ? "Task" : parts.joined(separator: " · "),
            day: task.plannedDay ?? task.dueDay
        )
    }

    private static func entryItem(_ entry: Entry) -> AskSourceItem {
        let preview = String(entry.body.replacingOccurrences(of: "\n", with: " ").prefix(140))
        return AskSourceItem(
            target: .entry(entry.id),
            badge: entry.type.displayName,
            isException: entry.type == .blocker,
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
