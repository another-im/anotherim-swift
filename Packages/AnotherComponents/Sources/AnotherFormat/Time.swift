import Foundation

/// Dates and spans as the app shows them. Every function takes the calendar
/// (its locale and time zone) and "now", so a test can fix them.
public struct TimeText: Sendable {
    public var calendar: Calendar
    public var locale: Locale { calendar.locale ?? .autoupdatingCurrent }

    public init(calendar: Calendar = .autoupdatingCurrent) {
        self.calendar = calendar
    }

    /// A time of day in the locale's own form: "14:05", "2:05 PM".
    public func clock(_ date: Date) -> String {
        date.formatted(style.hour().minute())
    }

    /// A chat row's or a call's time: today the clock, then "Yesterday", the
    /// weekday within a week, the day and month this year, the full date before.
    public func stamp(_ date: Date, now: Date = .now) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return clock(date) }
        return day(date, now: now, weekday: .abbreviated, month: .abbreviated)
    }

    /// A day's heading (transcript, call log): "Today", "Yesterday", the
    /// weekday within a week, "3 March", "3 March 2025".
    public func dayLabel(_ date: Date, now: Date = .now) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return named(date, now: now) }
        return day(date, now: now, weekday: .wide, month: .wide)
    }

    /// A month's heading in a gallery: "March 2026".
    public func monthLabel(_ date: Date) -> String {
        date.formatted(style.month(.wide).year()).capitalized(with: locale)
    }

    /// When someone was last seen, or a device last active: "5 minutes ago".
    public func lastSeen(_ date: Date, now: Date = .now) -> String {
        Date.AnchoredRelativeFormatStyle(anchor: date, presentation: .numeric, unitsStyle: .wide, locale: locale, calendar: calendar).format(now)
    }

    private var style: Date.FormatStyle {
        Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
    }

    private func day(_ date: Date, now: Date, weekday: Date.FormatStyle.Symbol.Weekday, month: Date.FormatStyle.Symbol.Month) -> String {
        let today = calendar.startOfDay(for: now)
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: today).day ?? .max
        if days == 1 { return named(date, now: now) }
        if (2..<7).contains(days) { return date.formatted(style.weekday(weekday)).capitalized(with: locale) }
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        return date.formatted(sameYear ? style.day().month(month) : style.day().month(month).year())
    }

    /// "Today", "Yesterday" in the locale's words.
    private func named(_ date: Date, now: Date) -> String {
        var style = Date.AnchoredRelativeFormatStyle(
            anchor: date, presentation: .named, unitsStyle: .wide,
            locale: locale, calendar: calendar, capitalizationContext: .beginningOfSentence
        )
        style.allowedFields = [.day]
        return style.format(now)
    }
}

/// A span as a player or a call shows it: "0:07", "12:34", "1:02:03".
public func duration(_ seconds: Double) -> String {
    let total = max(0, Int(seconds.rounded(.down)))
    let (hours, minutes, secs) = (total / 3600, total / 60 % 60, total % 60)
    return hours > 0
        ? String(format: "%d:%02d:%02d", hours, minutes, secs)
        : String(format: "%d:%02d", minutes, secs)
}
