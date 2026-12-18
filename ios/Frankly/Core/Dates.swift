import Foundation

/// `occurred_on` is a calendar date (`YYYY-MM-DD`), not an instant. It is read and
/// written in the user's own timezone so a late-evening entry never lands on the
/// neighbouring day ("Today is the user's, never the server's").
///
/// Months are the `YYYY-MM` strings the API expects. Labels are English, en-GB order
/// ("14 June"), matching the web app's `toLocaleDateString('en-GB', …)`.
enum CalendarDate {
    static func calendar(_ timezone: String?) -> Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timezone.flatMap(TimeZone.init(identifier:)) ?? .current
        cal.locale = Locale(identifier: "en_GB")
        cal.firstWeekday = 2
        return cal
    }

    static func string(from date: Date, timezone: String?) -> String {
        let c = calendar(timezone).dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    static func date(from string: String, timezone: String?) -> Date? {
        let parts = string.prefix(10).split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar(timezone).date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))
    }

    static func today(_ timezone: String?, now: Date = .now) -> String {
        string(from: now, timezone: timezone)
    }

    /// Shift a `YYYY-MM-DD` by ±n days.
    static func shiftDays(_ iso: String, _ delta: Int, timezone: String?) -> String {
        guard let d = date(from: iso, timezone: timezone),
              let shifted = calendar(timezone).date(byAdding: .day, value: delta, to: d)
        else { return iso }
        return string(from: shifted, timezone: timezone)
    }

    // MARK: Months

    static func currentMonth(_ timezone: String?, now: Date = .now) -> String {
        String(today(timezone, now: now).prefix(7))
    }

    static let monthNames = [
        "January", "February", "March", "April", "May", "June",
        "July", "August", "September", "October", "November", "December",
    ]

    /// `2026-06` (or a full date) → `June 2026`.
    static func monthLabel(_ month: String) -> String {
        let parts = month.split(separator: "-").compactMap { Int($0) }
        guard parts.count >= 2, (1...12).contains(parts[1]) else { return month }
        return "\(monthNames[parts[1] - 1]) \(parts[0])"
    }

    /// `2026-06` → `June`.
    static func monthName(_ month: String) -> String {
        let parts = month.split(separator: "-").compactMap { Int($0) }
        guard parts.count >= 2, (1...12).contains(parts[1]) else { return month }
        return monthNames[parts[1] - 1]
    }

    /// Shift a `YYYY-MM` by ±n months.
    static func shiftMonth(_ month: String, _ delta: Int) -> String {
        let parts = month.split(separator: "-").compactMap { Int($0) }
        guard parts.count >= 2 else { return month }
        let index = parts[0] * 12 + (parts[1] - 1) + delta
        return String(format: "%04d-%02d", index / 12, index % 12 + 1)
    }

    /// Day of month, days in month, and days left (excluding today) for "today".
    static func monthProgress(_ timezone: String?, now: Date = .now) -> (day: Int, days: Int, left: Int) {
        let cal = calendar(timezone)
        let day = cal.component(.day, from: now)
        let days = cal.range(of: .day, in: .month, for: now)?.count ?? 30
        return (day, days, days - day)
    }

    // MARK: Labels

    private static func formatted(_ iso: String, timezone: String?, _ template: String) -> String {
        guard let d = date(from: iso, timezone: timezone) else { return iso }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB")
        f.timeZone = calendar(timezone).timeZone
        f.setLocalizedDateFormatFromTemplate(template)
        return f.string(from: d)
    }

    /// `14 June`.
    static func dayMonth(_ iso: String, timezone: String?) -> String {
        formatted(iso, timezone: timezone, "dMMMM")
    }

    /// `14 Jun`.
    static func shortDate(_ iso: String, timezone: String?) -> String {
        formatted(iso, timezone: timezone, "dMMM")
    }

    /// `14 June 2026`.
    static func longDate(_ iso: String, timezone: String?) -> String {
        formatted(iso, timezone: timezone, "dMMMMyyyy")
    }

    /// "Today", "Yesterday", or `Mon 14 June` (Activity's day headings).
    static func heading(for iso: String, timezone: String?, now: Date = .now) -> String {
        switch dayDiff(iso, timezone: timezone, now: now) {
        case 0: "Today"
        case 1: "Yesterday"
        default: formatted(iso, timezone: timezone, "EEEdMMMM")
        }
    }

    /// "today" / "yesterday" / "3 days ago" / "9 Jun" (`relativeDay`).
    static func relativeDay(_ iso: String, timezone: String?, now: Date = .now) -> String {
        guard let diff = dayDiff(iso, timezone: timezone, now: now) else { return iso }
        switch diff {
        case 0: return "today"
        case 1: return "yesterday"
        case 2..<7: return "\(diff) days ago"
        default: return shortDate(iso, timezone: timezone)
        }
    }

    /// "Monday 14 December" for the daily note's header.
    static func longToday(_ timezone: String?, now: Date = .now) -> String {
        formatted(today(timezone, now: now), timezone: timezone, "EEEEdMMMM")
    }

    /// Days from `iso` to today; positive in the past.
    static func dayDiff(_ iso: String, timezone: String?, now: Date = .now) -> Int? {
        guard let that = date(from: iso, timezone: timezone),
              let today = date(from: today(timezone, now: now), timezone: timezone)
        else { return nil }
        return calendar(timezone).dateComponents([.day], from: that, to: today).day
    }

    /// "Good morning" / "Good afternoon" / "Good evening", by the user's clock.
    static func greeting(_ timezone: String?, now: Date = .now) -> String {
        let hour = calendar(timezone).component(.hour, from: now)
        return hour < 12 ? "Good morning" : hour < 18 ? "Good afternoon" : "Good evening"
    }
}
