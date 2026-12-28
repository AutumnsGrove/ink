import Foundation

/// The daily-note settings from `_ink/settings.md` (D42, D75). Missing, malformed or out-of-range values
/// fall back to the defaults, exactly like `vault.ParseDailySettings` on the server.
public struct DailySettings: Equatable, Sendable {
    public static let defaultZone = "America/New_York"
    public static let defaultDayStart = 0

    public let timezone: String
    public let dayStart: Int

    public init(timezone: String = DailySettings.defaultZone, dayStart: Int = DailySettings.defaultDayStart) {
        self.timezone = timezone
        self.dayStart = dayStart
    }

    /// Reads `timezone` and `day_start` from the frontmatter of `_ink/settings.md`. Only 0, 3 and 4 are
    /// valid day starts; an unknown zone is ignored. Never fails, so a hand-edited file cannot block capture.
    public static func parse(_ content: String) -> DailySettings {
        var timezone = defaultZone
        var dayStart = defaultDayStart
        guard let lines = frontmatterLines(content) else { return DailySettings() }
        for raw in lines {
            let line = raw.hasSuffix("\r") ? String(raw.dropLast()) : raw
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard let colon = trimmed.firstIndex(of: ":") else { continue }
            let key = trimmed[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = unquoteYAML(String(trimmed[trimmed.index(after: colon)...]).trimmingCharacters(in: .whitespaces))
            switch key {
            case "timezone":
                if !value.isEmpty, TimeZone(identifier: value) != nil {
                    timezone = value
                }
            case "day_start":
                if let n = Int(value), n == 0 || n == 3 || n == 4 {
                    dayStart = n
                }
            default:
                break
            }
        }
        return DailySettings(timezone: timezone, dayStart: dayStart)
    }

    private static func frontmatterLines(_ content: String) -> [String]? {
        var rest: Substring
        if content.hasPrefix("---\n") {
            rest = content.dropFirst(4)
        } else if content.hasPrefix("---\r\n") {
            rest = content.dropFirst(5)
        } else {
            return nil
        }
        let lines = rest.split(separator: "\n", omittingEmptySubsequences: false)
        for (index, raw) in lines.enumerated() {
            let line = raw.hasSuffix("\r") ? raw.dropLast() : raw
            if line == "---" || line == "..." {
                return lines[..<index].map(String.init)
            }
        }
        return nil
    }

    private static func unquoteYAML(_ value: String) -> String {
        let chars = Array(value)
        guard chars.count >= 2 else { return value }
        if (chars[0] == "\"" && chars[chars.count - 1] == "\"")
            || (chars[0] == "'" && chars[chars.count - 1] == "'") {
            return String(chars[1..<(chars.count - 1)])
        }
        return value
    }
}

/// The server's answer for the logical day (`GET /api/today`).
public struct TodayInfo: Equatable, Sendable {
    public let date: String
    public let path: String
    public let time: String
    public let zone: String
    public let dayStart: Int

    public init(date: String, path: String, time: String, zone: String, dayStart: Int) {
        self.date = date
        self.path = path
        self.time = time
        self.zone = zone
        self.dayStart = dayStart
    }
}

/// One cell in the month grid: a date plus its day number, or an empty padding cell.
public struct CalendarCell: Equatable, Sendable {
    public let date: String?
    public let day: Int?

    public init(date: String?, day: Int?) {
        self.date = date
        self.day = day
    }
}

/// The daily-note rule (D42, D75, D112), mirroring `vault.ComputeToday` and the web's `daily.ts`.
public enum Daily {
    public static let settingsPath = "_ink/settings.md"

    public static func loadSettings(using reader: VaultReader) -> DailySettings {
        guard let content = try? reader.readNote(path: settingsPath) else { return DailySettings() }
        return DailySettings.parse(content)
    }

    public static func computeToday(now: Date, settings: DailySettings) -> TodayInfo {
        computeToday(now: now, zone: settings.timezone, dayStart: settings.dayStart)
    }

    /// The day starts at midnight by default or at 3 or 4 am, in the one home time zone; before the
    /// day-start hour the logical day is the previous date. The capture clock is always the wall clock in
    /// the home zone, even when it points at the previous day's note.
    public static func computeToday(now: Date, zone: String, dayStart: Int) -> TodayInfo {
        var zoneName = zone
        var start = (dayStart == 0 || dayStart == 3 || dayStart == 4) ? dayStart : DailySettings.defaultDayStart
        var location = TimeZone(identifier: zoneName)
        if location == nil {
            zoneName = DailySettings.defaultZone
            start = DailySettings.defaultDayStart
            location = TimeZone(identifier: zoneName)
        }
        let tz = location ?? TimeZone(identifier: DailySettings.defaultZone) ?? TimeZone(secondsFromGMT: 0)!

        var localCalendar = Calendar(identifier: .gregorian)
        localCalendar.timeZone = tz
        localCalendar.locale = Locale(identifier: "en_US_POSIX")
        let parts = localCalendar.dateComponents([.year, .month, .day, .hour, .minute], from: now)
        let hour = parts.hour ?? 0
        let minute = parts.minute ?? 0

        var utcCalendar = Calendar(identifier: .gregorian)
        utcCalendar.timeZone = TimeZone(identifier: "UTC")!
        utcCalendar.locale = Locale(identifier: "en_US_POSIX")
        let base = utcCalendar.date(from: DateComponents(year: parts.year, month: parts.month, day: parts.day)) ?? now
        let logical = hour < start ? (utcCalendar.date(byAdding: .day, value: -1, to: base) ?? base) : base
        let date = isoDate(logical, calendar: utcCalendar)
        return TodayInfo(
            date: date,
            path: dailyPath(date),
            time: String(format: "%02d:%02d", hour, minute),
            zone: zoneName,
            dayStart: start
        )
    }

    public static func dailyPath(_ date: String) -> String {
        "Journal/\(date.prefix(4))/\(date).md"
    }

    /// The date inside a `Journal/YYYY/YYYY-MM-DD.md` path, or nil for any other note.
    public static func date(fromDailyPath path: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: #"^Journal/\d{4}/(\d{4}-\d{2}-\d{2})\.md$"#) else {
            return nil
        }
        let range = NSRange(path.startIndex..., in: path)
        guard let match = regex.firstMatch(in: path, range: range), match.numberOfRanges == 2,
              let capture = Range(match.range(at: 1), in: path) else {
            return nil
        }
        return String(path[capture])
    }

    /// Calendar arithmetic on a `YYYY-MM-DD` date, free of zone and DST effects.
    public static func addDays(_ date: String, _ delta: Int) -> String {
        let calendar = utcCalendar()
        guard let base = parseDate(date, calendar: calendar),
              let shifted = calendar.date(byAdding: .day, value: delta, to: base) else {
            return date
        }
        return isoDate(shifted, calendar: calendar)
    }

    public static func formatDayHeading(_ date: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_GB")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "EEEE, d MMMM"
        let calendar = utcCalendar()
        guard let day = parseDate(date, calendar: calendar) else { return date }
        return formatter.string(from: day)
    }

    public static func monthHeading(year: Int, month: Int) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_GB")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "MMMM yyyy"
        let calendar = utcCalendar()
        guard let first = calendar.date(from: DateComponents(year: year, month: month, day: 1)) else {
            return "\(month) \(year)"
        }
        return formatter.string(from: first)
    }

    /// A Monday-first month grid, padded to whole weeks (the dots come from the caller's note list).
    public static func monthCalendar(year: Int, month: Int) -> [CalendarCell] {
        let calendar = utcCalendar()
        guard let first = calendar.date(from: DateComponents(year: year, month: month, day: 1)),
              let days = calendar.range(of: .day, in: .month, for: first) else {
            return []
        }
        let weekday = calendar.component(.weekday, from: first)
        let lead = (weekday + 5) % 7
        var cells: [CalendarCell] = []
        for _ in 0..<lead {
            cells.append(CalendarCell(date: nil, day: nil))
        }
        let monthString = String(format: "%02d", month)
        for day in days {
            cells.append(CalendarCell(date: String(format: "%04d-%@-%02d", year, monthString, day), day: day))
        }
        while cells.count % 7 != 0 {
            cells.append(CalendarCell(date: nil, day: nil))
        }
        return cells
    }

    /// The dates that already have a daily note, from the vault's note list.
    public static func journalDates(from notes: [NoteSummary]) -> Set<String> {
        var dates: Set<String> = []
        for note in notes {
            if let date = date(fromDailyPath: note.path) {
                dates.insert(date)
            }
        }
        return dates
    }

    private static func utcCalendar() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }

    private static func parseDate(_ string: String, calendar: Calendar) -> Date? {
        let parts = string.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    private static func isoDate(_ date: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}
