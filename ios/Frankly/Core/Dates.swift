import Foundation

/// `occurred_on` is a calendar date (`YYYY-MM-DD`), not an instant. It is read and
/// written in the user's own timezone so a late-evening entry never lands on the
/// neighbouring day.
enum CalendarDate {
    static func calendar(_ timezone: String?) -> Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timezone.flatMap(TimeZone.init(identifier:)) ?? .current
        return cal
    }

    static func string(from date: Date, timezone: String?) -> String {
        let c = calendar(timezone).dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    static func date(from string: String, timezone: String?) -> Date? {
        let parts = string.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar(timezone).date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))
    }

    /// "Today", "Yesterday", or e.g. "Mon 14 Dec", for a list section header.
    static func heading(for string: String, timezone: String?) -> String {
        guard let date = date(from: string, timezone: timezone) else { return string }
        let cal = calendar(timezone)
        if cal.isDateInToday(date) { return "Today" }
        if cal.isDateInYesterday(date) { return "Yesterday" }
        var style = Date.FormatStyle(date: .abbreviated, time: .omitted).weekday(.abbreviated)
        style.timeZone = cal.timeZone
        return date.formatted(style)
    }
}
