import Foundation

// MARK: - Goal Types

enum GoalLevel: String, CaseIterable, Codable, Sendable, Comparable {
    case vision
    case year
    case quarter
    case month
    case week

    var rank: Int {
        switch self {
        case .vision: return 0
        case .year: return 1
        case .quarter: return 2
        case .month: return 3
        case .week: return 4
        }
    }

    var displayName: String {
        rawValue.capitalized
    }

    var allowedChildLevels: [GoalLevel] {
        GoalLevel.allCases.filter { $0.rank > rank }
    }

    static func < (lhs: GoalLevel, rhs: GoalLevel) -> Bool {
        lhs.rank < rhs.rank
    }
}

enum GoalState: String, CaseIterable, Codable, Sendable {
    case active
    case paused
    case completed

    var displayName: String { rawValue.capitalized }
}

enum ProgressMode: String, CaseIterable, Codable, Sendable {
    case manualPercent = "manual_percent"
    case manualValue = "manual_value"
    case automatic = "automatic"

    var displayName: String {
        switch self {
        case .manualPercent: return "Manual (%)"
        case .manualValue: return "Manual (Current / Target)"
        case .automatic: return "Automatic"
        }
    }
}

struct Goal: Identifiable, Hashable, Sendable, Codable {
    var id: UUID
    var parentID: UUID?
    var level: GoalLevel
    var periodStart: LocalDay?
    var periodEnd: LocalDay?
    var title: String
    var purpose: String
    var successCriterion: String
    var state: GoalState
    var progressMode: ProgressMode
    var manualPercent: Double
    var manualCurrent: Double
    var manualTarget: Double
    var sortOrder: Int
    var isArchived: Bool
    var createdAt: Date
    var updatedAt: Date

    var dateRange: DateRange? {
        guard let start = periodStart, let end = periodEnd else { return nil }
        return DateRange(start: start, end: end)
    }

    var periodLabel: String {
        let cal = PlanningCalendar.shared
        guard let start = periodStart, let end = periodEnd else { return "Ongoing" }
        switch level {
        case .vision: return "Ongoing"
        case .year:
            return start.year == end.year ? "\(start.year)" : "\(start.year)–\(end.year)"
        case .quarter:
            let q = ((start.month - 1) / 3) + 1
            return "Q\(q) \(start.year)"
        case .month:
            return cal.formatDisplay(start, style: .monthYear)
        case .week:
            return cal.isoWeek(of: start).label
        }
    }
}

struct GoalProgressSnapshot: Equatable, Sendable {
    /// Unrounded calculated percentage (0...100), nil if automatic goal has no direct items.
    let underlyingPercent: Double?
    /// Effective percentage used for display & parent rollup (explicit completion -> 100, empty auto -> 0).
    let effectivePercent: Double
    let isEmptyAutomatic: Bool
    let isPendingCompletionConfirmation: Bool
    let needsAttention: Bool

    var displayText: String {
        if isEmptyAutomatic && effectivePercent < 100 {
            return "No items"
        }
        let rounded = Int(effectivePercent.rounded())
        if isPendingCompletionConfirmation {
            return "\(rounded)% · Confirm"
        }
        return "\(rounded)%"
    }
}

// MARK: - Task Types

enum TaskState: String, CaseIterable, Codable, Sendable {
    case open
    case done
    case canceled

    var displayName: String { rawValue.capitalized }
}

struct TaskItem: Identifiable, Hashable, Sendable, Codable {
    var id: UUID
    var goalID: UUID?
    var title: String
    var details: String
    var dueDay: LocalDay?
    var plannedDay: LocalDay?
    /// Minutes from local midnight (0...1439). Both start & end must be set together or both nil.
    var startMinutes: Int?
    var endMinutes: Int?
    var state: TaskState
    var completedAt: Date?
    var isPriority: Bool
    var recurrenceID: UUID?
    var originalOccurrenceDay: LocalDay?
    var isSkipped: Bool
    var sortOrder: Int
    var createdAt: Date
    var updatedAt: Date

    var isTimed: Bool {
        plannedDay != nil && startMinutes != nil && endMinutes != nil
    }

    var isAllDay: Bool {
        plannedDay != nil && startMinutes == nil && endMinutes == nil
    }

    var isBacklog: Bool {
        plannedDay == nil
    }

    var durationMinutes: Int {
        guard let s = startMinutes, let e = endMinutes, e > s else { return 0 }
        return e - s
    }

    var timeLabel: String? {
        guard let s = startMinutes, let e = endMinutes else { return nil }
        let cal = PlanningCalendar.shared
        return "\(cal.formatTime(minutes: s))–\(cal.formatTime(minutes: e))"
    }
}

// MARK: - Recurrence Types

enum RecurrencePattern: String, CaseIterable, Codable, Sendable {
    case daily
    case weekdays
    case weekly

    var displayName: String {
        switch self {
        case .daily: return "Daily"
        case .weekdays: return "Weekdays (Mon–Fri)"
        case .weekly: return "Selected Weekdays"
        }
    }
}

enum RecurrenceEditScope: String, CaseIterable, Sendable {
    case thisOccurrence
    case thisAndFuture

    var displayName: String {
        switch self {
        case .thisOccurrence: return "This occurrence"
        case .thisAndFuture: return "This and future"
        }
    }
}

struct TaskSeries: Identifiable, Hashable, Sendable, Codable {
    var id: UUID
    var pattern: RecurrencePattern
    /// Bitmask where bit `(isoWeekday - 1)` is set: Mon=1, Tue=2, Wed=4, Thu=8, Fri=16, Sat=32, Sun=64.
    var weekdayMask: Int
    var startDay: LocalDay
    var endDay: LocalDay?
    var goalID: UUID?
    var title: String
    var details: String
    var startMinutes: Int?
    var endMinutes: Int?
    /// ISO `YYYY-MM-DD` dates explicitly skipped/deleted from this series.
    var skippedDays: Set<LocalDay>
    var createdAt: Date
    var updatedAt: Date
}

// MARK: - Journal & Entry Types

enum EntryType: String, CaseIterable, Codable, Sendable {
    case morningAchieved = "morning_achieved"
    case morningPriority = "morning_priority"
    case morningBlocker = "morning_blocker"
    case observation
    case decision
    case achievement
    case blocker
    case weeklyReflection = "weekly_reflection"
    case weeklyNextSteps = "weekly_next_steps"
    case yearlyReflection = "yearly_reflection"
    case yearlyNextSteps = "yearly_next_steps"

    var displayName: String {
        switch self {
        case .morningAchieved: return "Morning · Yesterday"
        case .morningPriority: return "Morning · Today"
        case .morningBlocker: return "Morning · Blocker / Learning"
        case .observation: return "Observation"
        case .decision: return "Decision"
        case .achievement: return "Achievement"
        case .blocker: return "Blocker"
        case .weeklyReflection: return "Weekly Reflection"
        case .weeklyNextSteps: return "Weekly Next Steps"
        case .yearlyReflection: return "Yearly Reflection"
        case .yearlyNextSteps: return "Yearly Next Steps"
        }
    }

    var isMorningField: Bool {
        switch self {
        case .morningAchieved, .morningPriority, .morningBlocker: return true
        default: return false
        }
    }

    var isFreeformNote: Bool {
        switch self {
        case .observation, .decision, .achievement, .blocker: return true
        default: return false
        }
    }

    var isReviewField: Bool {
        switch self {
        case .weeklyReflection, .weeklyNextSteps, .yearlyReflection, .yearlyNextSteps: return true
        default: return false
        }
    }

    var systemImage: String {
        switch self {
        case .morningAchieved: return "checkmark.seal"
        case .morningPriority: return "target"
        case .morningBlocker: return "lightbulb"
        case .observation: return "eye"
        case .decision: return "signpost.right"
        case .achievement: return "star"
        case .blocker: return "exclamationmark.triangle"
        case .weeklyReflection, .yearlyReflection: return "text.book.closed"
        case .weeklyNextSteps, .yearlyNextSteps: return "arrow.right.circle"
        }
    }

    static var freeformTypes: [EntryType] {
        [.observation, .decision, .achievement, .blocker]
    }
}

struct Entry: Identifiable, Hashable, Sendable, Codable {
    var id: UUID
    /// For morning/notes: civil planning day. For weekly review: Monday of ISO week. For yearly review: Jan 1.
    var localDay: LocalDay
    var type: EntryType
    var body: String
    var goalIDs: [UUID]
    var createdAt: Date
    var updatedAt: Date
}

// MARK: - Linked Files

enum LinkedFileTargetType: String, CaseIterable, Codable, Sendable {
    case goal
    case task
    case entry
    case libraryNote = "library_note"
}

// MARK: - Cross-Year References (Client GSAs, Playbooks, Reference Docs)

struct LibraryNote: Identifiable, Hashable, Sendable, Codable {
    var id: UUID
    var title: String
    var category: String
    var body: String
    var isPinned: Bool
    var goalIDs: [UUID]
    var createdAt: Date
    var updatedAt: Date
}

struct LinkedFile: Identifiable, Hashable, Sendable, Codable {
    var id: UUID
    var targetType: LinkedFileTargetType
    var targetID: UUID
    var displayName: String
    var lastKnownPath: String
    var bookmarkData: Data
    var note: String
    var createdAt: Date
    var updatedAt: Date
}

enum LinkedFileStatus: Equatable, Sendable {
    case available(url: URL, isDirectory: Bool)
    case missing(reason: String)
}

// MARK: - Append-Only History Events

struct EventRecord: Identifiable, Hashable, Sendable, Codable {
    var id: UUID
    var occurredAt: Date
    var eventDay: LocalDay
    var entityType: String
    var entityID: UUID
    var action: String
    var beforeJSON: String
    var afterJSON: String
    var goalPathSnapshot: String
}

// MARK: - Preferences & Metadata

struct VaultMetadata: Equatable, Sendable, Codable {
    static let currentFormatIdentifier = "arah-vault"
    static let currentSchemaVersion: Int64 = 2

    var formatIdentifier: String
    var schemaVersion: Int64
    var createdAt: Date
    var planningTimeZone: String
}

struct AppPreferences: Equatable, Sendable, Codable {
    var morningReminderEnabled: Bool = false
    /// Minutes from midnight Jakarta time (default 05:00 = 300).
    var morningReminderMinutes: Int = 300
    var weeklyReviewReminderEnabled: Bool = false
    /// Minutes from midnight Jakarta time (default Sunday 19:00 = 1140).
    var weeklyReviewReminderMinutes: Int = 1140
    /// Idle lock timeout in minutes (1, 5, 15, or 30; default 5).
    var idleLockMinutes: Int = 5
    var lastSuccessfulExportAt: Date? = nil
    var showBackupReminderBanner: Bool = true
}

// MARK: - Quick Find & Backup Previews

enum QuickFindKind: String, Sendable {
    case goal = "Goal"
    case task = "Task"
    case entry = "Entry"
    case libraryNote = "Knowledge Base"
    case linkedFile = "File"
}

struct QuickFindResult: Identifiable, Hashable, Sendable {
    let id: String
    let kind: QuickFindKind
    let entityID: UUID
    let title: String
    let subtitle: String
    let day: LocalDay?
}

struct BackupPreview: Sendable, Equatable {
    let fileURL: URL
    let formatIdentifier: String
    let schemaVersion: Int64
    let earliestDay: LocalDay?
    let latestDay: LocalDay?
    let goalCount: Int
    let taskCount: Int
    let seriesCount: Int
    let entryCount: Int
    let libraryNoteCount: Int
    let linkedFileCount: Int
    let eventCount: Int
}

struct ActiveVaultPointer: Codable, Sendable, Equatable {
    let activeVaultID: String
    let activeKeychainAccount: String
    let previousVaultID: String?
    let previousKeychainAccount: String?
    let updatedAt: Date
}
