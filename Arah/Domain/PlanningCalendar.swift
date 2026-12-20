import Foundation

/// A civil calendar date in the fixed planning zone (`Asia/Jakarta`), serialized as `YYYY-MM-DD`.
struct LocalDay: Comparable, Hashable, Codable, Sendable, CustomStringConvertible {
    let year: Int
    let month: Int
    let day: Int

    var description: String { stringValue }

    var stringValue: String {
        String(format: "%04d-%02d-%02d", year, month, day)
    }

    init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    init?(parsing string: String) {
        let parts = string.split(separator: "-")
        guard parts.count == 3,
              parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]),
              (1...12).contains(m), (1...31).contains(d)
        else { return nil }
        self.year = y
        self.month = m
        self.day = d
        guard PlanningCalendar.shared.isValid(self) else { return nil }
    }

    static func < (lhs: LocalDay, rhs: LocalDay) -> Bool {
        if lhs.year != rhs.year { return lhs.year < rhs.year }
        if lhs.month != rhs.month { return lhs.month < rhs.month }
        return lhs.day < rhs.day
    }
}

struct DateRange: Equatable, Hashable, Sendable {
    let start: LocalDay
    let end: LocalDay

    var isValid: Bool { start <= end }

    func contains(_ day: LocalDay) -> Bool {
        day >= start && day <= end
    }

    func overlaps(_ other: DateRange) -> Bool {
        start <= other.end && other.start <= end
    }
}

struct ISOWeekIdentifier: Equatable, Hashable, Sendable {
    let yearForWeekOfYear: Int
    let weekOfYear: Int

    var label: String {
        String(format: "W%02d · %04d", weekOfYear, yearForWeekOfYear)
    }
}

/// Injectable clock so tests never depend on wall-clock time.
protocol PlanningClock: Sendable {
    var now: Date { get }
}

struct SystemClock: PlanningClock {
    var now: Date { Date() }
}

struct FixedClock: PlanningClock {
    let now: Date
}

/// Gregorian calendar fixed to `Asia/Jakarta` (WIB, UTC+7), Monday week start, ISO week numbering.
/// Always uses calendar arithmetic and never assumes a day is a fixed second count.
struct PlanningCalendar: Sendable {
    static let timeZoneIdentifier = "Asia/Jakarta"
    static let shared = PlanningCalendar()

    let timeZone: TimeZone

    init(timeZone: TimeZone = TimeZone(identifier: PlanningCalendar.timeZoneIdentifier)!) {
        self.timeZone = timeZone
    }

    private func makeCalendar() -> Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        cal.firstWeekday = 2 // Monday
        cal.minimumDaysInFirstWeek = 4 // ISO 8601 week numbering
        cal.locale = Locale(identifier: "en_US_POSIX")
        return cal
    }

    func localDay(from instant: Date) -> LocalDay {
        let cal = makeCalendar()
        let comps = cal.dateComponents([.year, .month, .day], from: instant)
        return LocalDay(year: comps.year ?? 2026, month: comps.month ?? 1, day: comps.day ?? 1)
    }

    func localMinutesOfDay(from instant: Date) -> Int {
        let cal = makeCalendar()
        let comps = cal.dateComponents([.hour, .minute], from: instant)
        return (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
    }

    func startOfDay(for day: LocalDay) -> Date {
        let cal = makeCalendar()
        var comps = DateComponents()
        comps.calendar = cal
        comps.timeZone = timeZone
        comps.year = day.year
        comps.month = day.month
        comps.day = day.day
        comps.hour = 0
        comps.minute = 0
        comps.second = 0
        return cal.date(from: comps) ?? Date()
    }

    func date(for day: LocalDay, minutesOfDay: Int) -> Date {
        let cal = makeCalendar()
        let clamped = max(0, min(23 * 60 + 59, minutesOfDay))
        var comps = DateComponents()
        comps.calendar = cal
        comps.timeZone = timeZone
        comps.year = day.year
        comps.month = day.month
        comps.day = day.day
        comps.hour = clamped / 60
        comps.minute = clamped % 60
        comps.second = 0
        return cal.date(from: comps) ?? startOfDay(for: day)
    }

    func isValid(_ day: LocalDay) -> Bool {
        let cal = makeCalendar()
        var comps = DateComponents()
        comps.year = day.year
        comps.month = day.month
        comps.day = day.day
        comps.hour = 12
        guard let date = cal.date(from: comps) else { return false }
        let check = cal.dateComponents([.year, .month, .day], from: date)
        return check.year == day.year && check.month == day.month && check.day == day.day
    }

    func addingDays(_ offset: Int, to day: LocalDay) -> LocalDay {
        let cal = makeCalendar()
        let base = date(for: day, minutesOfDay: 12 * 60)
        guard let moved = cal.date(byAdding: .day, value: offset, to: base) else { return day }
        return localDay(from: moved)
    }

    func daysBetween(_ start: LocalDay, and end: LocalDay) -> Int {
        let cal = makeCalendar()
        let d1 = startOfDay(for: start)
        let d2 = startOfDay(for: end)
        return cal.dateComponents([.day], from: d1, to: d2).day ?? 0
    }

    /// Returns 1 for Monday, 2 for Tuesday, ..., 7 for Sunday.
    func isoWeekday(of day: LocalDay) -> Int {
        let cal = makeCalendar()
        let weekday = cal.component(.weekday, from: date(for: day, minutesOfDay: 12 * 60))
        // Calendar weekday: Sunday = 1, Monday = 2, ..., Saturday = 7
        return weekday == 1 ? 7 : weekday - 1
    }

    func weekRange(containing day: LocalDay) -> DateRange {
        let weekday = isoWeekday(of: day) // 1 = Mon ... 7 = Sun
        let monday = addingDays(-(weekday - 1), to: day)
        let sunday = addingDays(6, to: monday)
        return DateRange(start: monday, end: sunday)
    }

    func isoWeek(of day: LocalDay) -> ISOWeekIdentifier {
        let cal = makeCalendar()
        let d = date(for: day, minutesOfDay: 12 * 60)
        let comps = cal.dateComponents([.yearForWeekOfYear, .weekOfYear], from: d)
        return ISOWeekIdentifier(
            yearForWeekOfYear: comps.yearForWeekOfYear ?? day.year,
            weekOfYear: comps.weekOfYear ?? 1
        )
    }

    func monthRange(containing day: LocalDay) -> DateRange {
        let cal = makeCalendar()
        let first = LocalDay(year: day.year, month: day.month, day: 1)
        let range = cal.range(of: .day, in: .month, for: date(for: first, minutesOfDay: 12 * 60))
        let lastDay = range?.upperBound.advanced(by: -1) ?? 28
        return DateRange(start: first, end: LocalDay(year: day.year, month: day.month, day: lastDay))
    }

    func quarterRange(containing day: LocalDay) -> DateRange {
        let quarterStartMonth = ((day.month - 1) / 3) * 3 + 1
        let quarterEndMonth = quarterStartMonth + 2
        let start = LocalDay(year: day.year, month: quarterStartMonth, day: 1)
        let end = monthRange(containing: LocalDay(year: day.year, month: quarterEndMonth, day: 1)).end
        return DateRange(start: start, end: end)
    }

    func yearRange(containing day: LocalDay) -> DateRange {
        DateRange(
            start: LocalDay(year: day.year, month: 1, day: 1),
            end: LocalDay(year: day.year, month: 12, day: 31)
        )
    }

    func derivedPeriod(for level: GoalLevel, around day: LocalDay) -> (start: LocalDay?, end: LocalDay?) {
        switch level {
        case .vision: return (nil, nil)
        case .year:
            let r = yearRange(containing: day)
            return (r.start, r.end)
        case .quarter:
            let r = quarterRange(containing: day)
            return (r.start, r.end)
        case .month:
            let r = monthRange(containing: day)
            return (r.start, r.end)
        case .week:
            let r = weekRange(containing: day)
            return (r.start, r.end)
        }
    }

    func allDays(in range: DateRange) -> [LocalDay] {
        guard range.isValid else { return [] }
        var days: [LocalDay] = []
        var cursor = range.start
        while cursor <= range.end {
            days.append(cursor)
            cursor = addingDays(1, to: cursor)
        }
        return days
    }

    func formatDisplay(_ day: LocalDay, style: DisplayStyle = .medium) -> String {
        let df = DateFormatter()
        df.calendar = makeCalendar()
        df.timeZone = timeZone
        df.locale = Locale(identifier: "en_US")
        switch style {
        case .shortWeekday: df.dateFormat = "EEE d"
        case .weekdayMonthDay: df.dateFormat = "EEEE, d MMM"
        case .medium: df.dateFormat = "d MMM yyyy"
        case .full: df.dateFormat = "EEEE, d MMMM yyyy"
        case .monthYear: df.dateFormat = "MMMM yyyy"
        case .backupStamp: df.dateFormat = "yyyy-MM-dd-HHmm"
        }
        return df.string(from: date(for: day, minutesOfDay: 12 * 60))
    }

    func formatBackupTimestamp(_ instant: Date) -> String {
        let df = DateFormatter()
        df.calendar = makeCalendar()
        df.timeZone = timeZone
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd-HHmm"
        return df.string(from: instant)
    }

    func formatTime(minutes: Int) -> String {
        let h = max(0, min(23, minutes / 60))
        let m = max(0, min(59, minutes % 60))
        return String(format: "%02d:%02d", h, m)
    }

    func formatInstantShort(_ instant: Date) -> String {
        let df = DateFormatter()
        df.calendar = makeCalendar()
        df.timeZone = timeZone
        df.locale = Locale(identifier: "en_US")
        df.dateFormat = "d MMM, HH:mm"
        return df.string(from: instant)
    }

    enum DisplayStyle {
        case shortWeekday
        case weekdayMonthDay
        case medium
        case full
        case monthYear
        case backupStamp
    }
}

enum UTCInstantCoder {
    private static func makeFormatter() -> ISO8601DateFormatter {
        let fmt = ISO8601DateFormatter()
        fmt.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        fmt.timeZone = TimeZone(secondsFromGMT: 0)
        return fmt
    }

    static func encode(_ date: Date) -> String {
        makeFormatter().string(from: date)
    }

    static func decode(_ string: String) -> Date? {
        if let d = makeFormatter().date(from: string) { return d }
        let fallback = ISO8601DateFormatter()
        fallback.formatOptions = [.withInternetDateTime]
        fallback.timeZone = TimeZone(secondsFromGMT: 0)
        return fallback.date(from: string)
    }
}
