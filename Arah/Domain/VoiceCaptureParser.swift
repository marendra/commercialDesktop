import Foundation

// MARK: - Destination & Draft

enum VoiceCaptureDestination: Equatable, Hashable, Sendable {
    case journal(EntryType)
    case task
    case libraryNote
    case askArah

    var kindTag: String {
        switch self {
        case .journal: "journal"
        case .task: "task"
        case .libraryNote: "library_note"
        case .askArah: "ask_arah"
        }
    }

    var displayName: String {
        switch self {
        case .journal: "Journal"
        case .task: "Task"
        case .libraryNote: "Knowledge Base"
        case .askArah: "Ask Arah"
        }
    }

    var systemImage: String {
        switch self {
        case .journal: "book.pages"
        case .task: "checkmark.circle"
        case .libraryNote: "books.vertical"
        case .askArah: "sparkles"
        }
    }

    var journalType: EntryType {
        if case .journal(let type) = self, type.isFreeformNote {
            return type
        }
        return .observation
    }

    static var pickerCases: [VoiceCaptureDestination] {
        [.journal(.observation), .task, .libraryNote, .askArah]
    }
}

struct VoiceCaptureDraft: Equatable, Sendable {
    enum Source: Equatable, Sendable {
        case deterministic
        case onDeviceModel
    }

    var destination: VoiceCaptureDestination
    var title: String
    var body: String
    var entryDay: LocalDay
    var plannedDay: LocalDay?
    var startMinutes: Int?
    var endMinutes: Int?
    var category: String
    var isPinned: Bool
    var goalHint: String?
    var resolvedGoalIDs: [UUID]
    var warnings: [String]
    var rawTranscript: String
    var source: Source
    var isLowConfidence: Bool
}

// MARK: - Optional Hybrid On-Device Model Contract (Zero DB Access)

struct VoiceCaptureProposal: Codable, Equatable, Sendable {
    var destination: String?
    var journalType: String?
    var title: String?
    var body: String?
    var relativeDay: String?
    var time24h: String?
    var category: String?
    var goalHint: String?
}

protocol VoiceCaptureInterpreting: Sendable {
    func interpret(_ transcript: String) async throws -> VoiceCaptureProposal
}

enum VoiceCaptureValidator {
    private static let weekdayMap: [String: Int] = [
        "monday": 1, "tuesday": 2, "wednesday": 3, "thursday": 4,
        "friday": 5, "saturday": 6, "sunday": 7
    ]

    static func validate(
        proposal: VoiceCaptureProposal,
        rawTranscript: String,
        today: LocalDay,
        goals: [Goal],
        calendar: PlanningCalendar = .shared
    ) -> VoiceCaptureDraft? {
        let trimmedRaw = rawTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedRaw.isEmpty else { return nil }
        guard let destString = proposal.destination?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else {
            return nil
        }

        let destination: VoiceCaptureDestination
        switch destString {
        case "journal":
            let jType = parseFreeformEntryType(proposal.journalType) ?? .observation
            destination = .journal(jType)
        case "task":
            destination = .task
        case "library_note", "library", "reference":
            destination = .libraryNote
        case "ask_arah", "ask":
            destination = .askArah
        default:
            return nil
        }

        var warnings: [String] = []
        var entryDay = today
        var plannedDay: LocalDay? = nil
        var startMinutes: Int? = nil
        var endMinutes: Int? = nil

        if let rawRel = proposal.relativeDay?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           !rawRel.isEmpty {
            if let resolved = resolveRelativeDay(rawRel, today: today, calendar: calendar) {
                switch destination {
                case .task:
                    plannedDay = resolved
                case .journal:
                    entryDay = resolved
                case .libraryNote, .askArah:
                    break
                }
            } else {
                warnings.append("Unrecognized date phrase “\(rawRel)” — please verify the date.")
            }
        }

        if destination == .task,
           let rawTime = proposal.time24h?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawTime.isEmpty {
            if let start = parse24hTime(rawTime) {
                startMinutes = start
                endMinutes = min(start + 30, 23 * 60 + 59)
                if plannedDay == nil { plannedDay = today }
            } else {
                warnings.append("Couldn’t read time “\(rawTime)” — please set it manually.")
            }
        }

        // Security/grounding check: reject any goalHint not literally present in the spoken transcript.
        var verifiedHint: String? = nil
        if let candidate = proposal.goalHint?.trimmingCharacters(in: .whitespacesAndNewlines), !candidate.isEmpty {
            if normalizedContains(haystack: trimmedRaw, needle: candidate) {
                verifiedHint = candidate
            } else {
                warnings.append("Ignored unmatched topic hint “\(candidate)” because it wasn’t in your note.")
            }
        }

        let goalMatch = matchGoals(hint: verifiedHint, in: goals)
        warnings.append(contentsOf: goalMatch.warnings)

        let rawTitle = proposal.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let rawBody = proposal.body?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        let title: String
        let body: String
        switch destination {
        case .task:
            title = rawTitle.isEmpty ? VoiceCaptureParser.fallbackTitle(from: trimmedRaw) : rawTitle
            body = rawBody == title ? "" : rawBody
        case .libraryNote:
            title = rawTitle.isEmpty ? VoiceCaptureParser.fallbackTitle(from: trimmedRaw) : rawTitle
            body = rawBody.isEmpty ? trimmedRaw : rawBody
        case .journal:
            title = ""
            body = rawBody.isEmpty ? trimmedRaw : rawBody
        case .askArah:
            title = ""
            body = rawBody.isEmpty ? trimmedRaw : rawBody
        }

        let category = normalizeCategory(proposal.category, transcript: trimmedRaw)

        return VoiceCaptureDraft(
            destination: destination,
            title: title,
            body: body,
            entryDay: entryDay,
            plannedDay: plannedDay,
            startMinutes: startMinutes,
            endMinutes: endMinutes,
            category: category,
            isPinned: false,
            goalHint: verifiedHint,
            resolvedGoalIDs: goalMatch.ids,
            warnings: warnings,
            rawTranscript: trimmedRaw,
            source: .onDeviceModel,
            isLowConfidence: false
        )
    }

    static func parseFreeformEntryType(_ raw: String?) -> EntryType? {
        switch raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "observation", "note": return .observation
        case "decision": return .decision
        case "achievement", "win": return .achievement
        case "blocker", "issue", "risk": return .blocker
        default: return nil
        }
    }

    static func resolveRelativeDay(
        _ token: String,
        today: LocalDay,
        calendar: PlanningCalendar = .shared
    ) -> LocalDay? {
        let key = token.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "-", with: "_")
            .replacingOccurrences(of: " ", with: "_")
        switch key {
        case "today":
            return today
        case "tomorrow":
            return calendar.addingDays(1, to: today)
        case "yesterday":
            return calendar.addingDays(-1, to: today)
        default:
            if key.hasPrefix("next_"), let target = weekdayMap[String(key.dropFirst(5))] {
                let current = calendar.isoWeekday(of: today)
                let delta = ((target - current) + 7) % 7
                return calendar.addingDays(delta == 0 ? 7 : delta, to: today)
            }
            if let target = weekdayMap[key] {
                let current = calendar.isoWeekday(of: today)
                let delta = ((target - current) + 7) % 7
                return calendar.addingDays(delta == 0 ? 7 : delta, to: today)
            }
            return nil
        }
    }

    static func parse24hTime(_ raw: String) -> Int? {
        let parts = raw.split(separator: ":")
        guard parts.count == 2,
              let hour = Int(parts[0]), (0...23).contains(hour),
              let minute = Int(parts[1]), (0...59).contains(minute)
        else { return nil }
        return hour * 60 + minute
    }

    static func matchGoals(hint: String?, in goals: [Goal]) -> (ids: [UUID], warnings: [String]) {
        guard let hint = hint?.trimmingCharacters(in: .whitespacesAndNewlines), !hint.isEmpty else {
            return ([], [])
        }
        let active = goals.filter { !$0.isArchived }
        let normalizedHint = normalizeForMatch(hint)
        guard !normalizedHint.isEmpty else { return ([], []) }

        let exact = active.filter { normalizeForMatch($0.title) == normalizedHint }
        if exact.count == 1 {
            return ([exact[0].id], [])
        }

        let tokenMatches = active.filter { goal in
            let titleNorm = normalizeForMatch(goal.title)
            return titleNorm.contains(normalizedHint) || normalizedHint.contains(titleNorm)
        }
        if tokenMatches.count == 1 {
            return ([tokenMatches[0].id], [])
        }
        if tokenMatches.count > 1 {
            return ([], ["“\(hint)” matches multiple goals — choose the goal link manually."])
        }
        return ([], ["No active goal matched “\(hint)” — you can pick one manually."])
    }

    static func normalizedContains(haystack: String, needle: String) -> Bool {
        let h = normalizeForMatch(haystack)
        let n = normalizeForMatch(needle)
        guard !n.isEmpty else { return false }
        return h.contains(n)
    }

    static func normalizeForMatch(_ text: String) -> String {
        let lowered = text.lowercased()
            .replacingOccurrences(of: "-", with: " ")
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: ".", with: " ")
        return lowered
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    static func normalizeCategory(_ raw: String?, transcript: String) -> String {
        if let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            return raw.prefix(1).uppercased() + raw.dropFirst()
        }
        let lower = transcript.lowercased()
        if lower.contains("contract") || lower.contains("gsa") || lower.contains("msa") || lower.contains("agreement") {
            return "Contract"
        }
        if lower.contains("playbook") || lower.contains("process") || lower.contains("sop") {
            return "Playbook"
        }
        if lower.contains("client") || lower.contains("customer") || lower.contains("pricing") {
            return "Client"
        }
        return "General"
    }
}

// MARK: - Deterministic English Parser (Fast Path)

enum VoiceCaptureParser {
    static let allowedCategories = ["General", "Client", "Contract", "Playbook", "Research"]

    static func parse(
        _ raw: String,
        today: LocalDay,
        goals: [Goal],
        calendar: PlanningCalendar = .shared
    ) -> VoiceCaptureDraft {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return VoiceCaptureDraft(
                destination: .journal(.observation),
                title: "",
                body: "",
                entryDay: today,
                plannedDay: nil,
                startMinutes: nil,
                endMinutes: nil,
                category: "General",
                isPinned: false,
                goalHint: nil,
                resolvedGoalIDs: [],
                warnings: [],
                rawTranscript: "",
                source: .deterministic,
                isLowConfidence: true
            )
        }

        let lower = trimmed.lowercased()
        var warnings: [String] = []

        // 1. Questions route directly to Ask Arah.
        if looksLikeQuestion(lower: lower, raw: trimmed) {
            return VoiceCaptureDraft(
                destination: .askArah,
                title: "",
                body: trimmed,
                entryDay: today,
                plannedDay: nil,
                startMinutes: nil,
                endMinutes: nil,
                category: "General",
                isPinned: false,
                goalHint: nil,
                resolvedGoalIDs: [],
                warnings: [],
                rawTranscript: trimmed,
                source: .deterministic,
                isLowConfidence: false
            )
        }

        // 2. Classify command prefix deterministically.
        var destination: VoiceCaptureDestination = .journal(.observation)
        var remainder = trimmed
        var matchedExplicit = false

        if let stripped = stripPrefix(trimmed, patterns: [
            #"^(?:please\s+)?(?:save|add|create|new|log|store)\s+(?:a\s+|an\s+|the\s+)?(?:library\s+(?:note|reference|entry)|knowledge\s+(?:base\s+)?(?:note|reference)|reference\s+note|reference|playbook|gsa|msa)\s*(?:for|about|on|regarding|:|-)?\s*"#
        ]) {
            destination = .libraryNote
            remainder = stripped.isEmpty ? trimmed : stripped
            matchedExplicit = true
        } else if let stripped = stripPrefix(trimmed, patterns: [
            #"^(?:please\s+)?(?:remind\s+me\s+to|add\s+(?:a\s+)?(?:new\s+)?(?:task|to[- ]?do)(?:\s+to)?|create\s+(?:a\s+)?(?:new\s+)?(?:task|to[- ]?do)(?:\s+to)?|schedule\s+(?:a\s+)?(?:task\s+to)?|put\s+(?:a\s+)?task\s+to)\s*[:,-]?\s*"#
        ]) {
            destination = .task
            remainder = stripped.isEmpty ? trimmed : stripped
            matchedExplicit = true
        } else if let stripped = stripPrefix(trimmed, patterns: [
            #"^(?:please\s+)?(?:log|add|write|record|create|save)\s+(?:a\s+|an\s+|new\s+)?decision\s*"#
        ]) {
            destination = .journal(.decision)
            remainder = cleanLeadingConnector(stripped.isEmpty ? trimmed : stripped)
            matchedExplicit = true
        } else if let stripped = stripPrefix(trimmed, patterns: [
            #"^(?:please\s+)?(?:log|add|write|record|create|save)\s+(?:a\s+|an\s+|new\s+)?(?:achievement|win|milestone)\s*"#
        ]) {
            destination = .journal(.achievement)
            remainder = cleanLeadingConnector(stripped.isEmpty ? trimmed : stripped)
            matchedExplicit = true
        } else if let stripped = stripPrefix(trimmed, patterns: [
            #"^(?:please\s+)?(?:log|add|write|record|create|save)\s+(?:a\s+|an\s+|new\s+)?(?:blocker|issue|risk|problem)\s*"#
        ]) {
            destination = .journal(.blocker)
            remainder = cleanLeadingConnector(stripped.isEmpty ? trimmed : stripped)
            matchedExplicit = true
        } else if let stripped = stripPrefix(trimmed, patterns: [
            #"^(?:please\s+)?(?:log|add|write|record|create|save)\s+(?:a\s+|an\s+|new\s+)?(?:journal(?:\s+(?:entry|note))?|observation|note)\s*"#
        ]) {
            destination = .journal(.observation)
            remainder = cleanLeadingConnector(stripped.isEmpty ? trimmed : stripped)
            matchedExplicit = true
        }

        if !matchedExplicit {
            warnings.append("Defaulted to Journal — switch destination above if this should be a Task or Reference.")
        }

        // 3. Extract topic / goal hint ("about Medco", "for ABC").
        // Check `trimmed` as fallback because prefix stripping can consume "for"/"about" on library commands.
        let goalHint = extractGoalHint(from: remainder) ?? extractGoalHint(from: trimmed)
        let goalMatch = VoiceCaptureValidator.matchGoals(hint: goalHint, in: goals)
        warnings.append(contentsOf: goalMatch.warnings)

        // 4. Extract relative date & optional clock time (WIB).
        var entryDay = today
        var plannedDay: LocalDay? = nil
        var startMinutes: Int? = nil
        var endMinutes: Int? = nil

        if let unsupported = detectUnsupportedDatePhrase(lower) {
            warnings.append("Couldn’t resolve “\(unsupported)” automatically — please check the date.")
        } else if let dayMatch = extractRelativeDay(from: remainder, today: today, calendar: calendar) {
            switch destination {
            case .task:
                plannedDay = dayMatch.day
                remainder = dayMatch.cleaned
            case .journal:
                entryDay = dayMatch.day
            case .libraryNote, .askArah:
                break
            }
        }

        if destination == .task, let timeMatch = extractTime(from: remainder) {
            startMinutes = timeMatch.startMinutes
            endMinutes = min(timeMatch.startMinutes + 30, 23 * 60 + 59)
            remainder = timeMatch.cleaned
            if plannedDay == nil { plannedDay = today }
        }

        // 5. Build clean title & body.
        let cleanedRemainder = remainder
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".,;:")))
        let finalContent = cleanedRemainder.isEmpty ? trimmed : capitalizeFirst(cleanedRemainder)

        let title: String
        let body: String
        switch destination {
        case .task:
            title = finalContent
            body = ""
        case .libraryNote:
            if let split = splitTitleAndBody(finalContent) {
                title = split.title
                body = split.body
            } else {
                title = fallbackTitle(from: finalContent)
                body = finalContent
            }
        case .journal:
            title = ""
            body = finalContent
        case .askArah:
            title = ""
            body = trimmed
        }

        let category = VoiceCaptureValidator.normalizeCategory(nil, transcript: trimmed)

        return VoiceCaptureDraft(
            destination: destination,
            title: title,
            body: body,
            entryDay: entryDay,
            plannedDay: plannedDay,
            startMinutes: startMinutes,
            endMinutes: endMinutes,
            category: category,
            isPinned: false,
            goalHint: goalHint,
            resolvedGoalIDs: goalMatch.ids,
            warnings: warnings,
            rawTranscript: trimmed,
            source: .deterministic,
            isLowConfidence: !matchedExplicit
        )
    }

    static func fallbackTitle(from text: String) -> String {
        let firstSentence = text
            .split(whereSeparator: { $0 == "\n" || $0 == "." || $0 == ":" })
            .first.map(String.init) ?? text
        let words = firstSentence.split(separator: " ").prefix(9).joined(separator: " ")
        let result = words.trimmingCharacters(in: .whitespacesAndNewlines)
        return capitalizeFirst(result.isEmpty ? String(text.prefix(60)) : result)
    }

    // MARK: - Helpers

    private static func looksLikeQuestion(lower: String, raw: String) -> Bool {
        if raw.hasSuffix("?") { return true }
        let prefixes = [
            "what ", "which ", "when ", "who ", "where ", "how many ",
            "show me ", "show my ", "list my ", "summarize ", "find my ", "find the ",
            "ask arah "
        ]
        return prefixes.contains { lower.hasPrefix($0) }
    }

    private static func stripPrefix(_ text: String, patterns: [String]) -> String? {
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
            let range = NSRange(text.startIndex..., in: text)
            if let match = regex.firstMatch(in: text, options: [], range: range),
               match.range.location == 0,
               let swiftRange = Range(match.range, in: text) {
                return String(text[swiftRange.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return nil
    }

    private static func cleanLeadingConnector(_ text: String) -> String {
        let stripped = stripPrefix(text, patterns: [#"^(?:that|:|-|—)\s*"#]) ?? text
        return stripped.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func splitTitleAndBody(_ text: String) -> (title: String, body: String)? {
        if let colonIdx = text.firstIndex(of: ":") {
            let left = String(text[..<colonIdx]).trimmingCharacters(in: .whitespacesAndNewlines)
            let right = String(text[text.index(after: colonIdx)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !left.isEmpty, !right.isEmpty, left.count <= 80 {
                return (capitalizeFirst(left), right)
            }
        }
        return nil
    }

    private static func extractGoalHint(from text: String) -> String? {
        let pattern = #"\b(?:about|regarding|for)\s+([A-Z0-9][A-Za-z0-9 &\-]{1,40}?)(?=\s*(?:[:.,]|today\b|tomorrow\b|yesterday\b|next\b|on\s+(?:mon|tue|wed|thu|fri|sat|sun)|at\s+\d|$))"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, options: [], range: range),
              let capture = Range(match.range(at: 1), in: text)
        else { return nil }
        let candidate = String(text[capture]).trimmingCharacters(in: .whitespacesAndNewlines)
        let stopWords: Set<String> = ["me", "my", "the", "a", "an", "this", "that", "today", "tomorrow"]
        guard !candidate.isEmpty, !stopWords.contains(candidate.lowercased()) else { return nil }
        return candidate
    }

    private static func detectUnsupportedDatePhrase(_ lower: String) -> String? {
        let patterns = [
            #"\bin\s+\d+\s+(?:day|days|week|weeks|month|months)\b"#,
            #"\bnext\s+(?:spring|summer|autumn|fall|winter|sprint|year|month|quarter)\b"#,
            #"\b(?:last|this)\s+(?:spring|summer|autumn|fall|winter)\b"#
        ]
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
               let match = regex.firstMatch(in: lower, range: NSRange(lower.startIndex..., in: lower)),
               let range = Range(match.range, in: lower) {
                return String(lower[range])
            }
        }
        return nil
    }

    private static func extractRelativeDay(
        from text: String,
        today: LocalDay,
        calendar: PlanningCalendar
    ) -> (day: LocalDay, cleaned: String)? {
        let patterns: [(String, (String) -> String)] = [
            (#"\b(next\s+(?:monday|tuesday|wednesday|thursday|friday|saturday|sunday))\b"#, { $0 }),
            (#"\b(?:on\s+)?(monday|tuesday|wednesday|thursday|friday|saturday|sunday)\b"#, { $0 }),
            (#"\b(tomorrow|today|yesterday)\b"#, { $0 })
        ]
        for (pattern, _) in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
            let range = NSRange(text.startIndex..., in: text)
            if let match = regex.firstMatch(in: text, options: [], range: range),
               let tokenRange = Range(match.range(at: 1), in: text),
               let fullRange = Range(match.range(at: 0), in: text) {
                let token = String(text[tokenRange])
                if let resolved = VoiceCaptureValidator.resolveRelativeDay(token, today: today, calendar: calendar) {
                    var cleaned = text
                    cleaned.removeSubrange(fullRange)
                    cleaned = collapseSpaces(cleaned)
                    return (resolved, cleaned)
                }
            }
        }
        return nil
    }

    private static func extractTime(from text: String) -> (startMinutes: Int, cleaned: String)? {
        let pattern = #"\bat\s+(\d{1,2})(?::(\d{2}))?\s*(am|pm)?\b"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, options: [], range: range),
              let hourRange = Range(match.range(at: 1), in: text),
              let fullRange = Range(match.range(at: 0), in: text),
              var hour = Int(text[hourRange])
        else { return nil }

        let minute: Int
        if match.range(at: 2).location != NSNotFound,
           let minRange = Range(match.range(at: 2), in: text),
           let parsedMin = Int(text[minRange]) {
            minute = parsedMin
        } else {
            minute = 0
        }

        if match.range(at: 3).location != NSNotFound,
           let ampmRange = Range(match.range(at: 3), in: text) {
            let ampm = text[ampmRange].lowercased()
            if ampm == "pm", hour < 12 { hour += 12 }
            if ampm == "am", hour == 12 { hour = 0 }
        }

        guard (0...23).contains(hour), (0...59).contains(minute) else { return nil }
        var cleaned = text
        cleaned.removeSubrange(fullRange)
        return (hour * 60 + minute, collapseSpaces(cleaned))
    }

    private static func collapseSpaces(_ text: String) -> String {
        text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    private static func capitalizeFirst(_ text: String) -> String {
        guard let first = text.first else { return text }
        return first.uppercased() + text.dropFirst()
    }
}
