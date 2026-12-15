import Foundation

@MainActor
enum ChatDateFormatting {
    static var autoupdatingCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = .autoupdatingCurrent
        calendar.timeZone = .autoupdatingCurrent
        return calendar
    }

    static var autoupdatingLocale: Locale {
        .autoupdatingCurrent
    }

    nonisolated static var autoupdatingTimeZone: TimeZone {
        .autoupdatingCurrent
    }

    static let timeOfDayFormatter = timeOfDayFormatter(locale: autoupdatingLocale)

    /// Hours and minutes as the locale and the person's 12- or 24-hour
    /// setting have them ("jmm"): 14:05, or 2:05 PM.
    nonisolated static func timeOfDayFormatter(locale: Locale) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = autoupdatingTimeZone
        formatter.setLocalizedDateFormatFromTemplate("jmm")
        return formatter
    }

    static let shortWeekdayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = autoupdatingLocale
        formatter.timeZone = autoupdatingTimeZone
        formatter.dateFormat = "E"
        return formatter
    }()

    static let dayAndMonthFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = autoupdatingLocale
        formatter.timeZone = autoupdatingTimeZone
        // 03.11, 11/03 or 3/11, in the locale's order.
        formatter.setLocalizedDateFormatFromTemplate("ddMM")
        return formatter
    }()

    static let dayMonthYearFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = autoupdatingLocale
        formatter.timeZone = autoupdatingTimeZone
        formatter.setLocalizedDateFormatFromTemplate("ddMMyy")
        return formatter
    }()

    /// when a correction was made, said beside the message's own time: the time on the message's day, the day on
    /// another, with the year when it is not the message's or not this one
    static func editedWhen(_ edited: Date, message: Date, now: Date = Date()) -> String {
        let calendar = autoupdatingCalendar
        if calendar.isDate(edited, inSameDayAs: message) { return timeOfDayFormatter.string(from: edited) }
        let year = calendar.component(.year, from: edited)
        let sameYear = year == calendar.component(.year, from: message) && year == calendar.component(.year, from: now)
        return (sameYear ? dayAndMonthFormatter : dayMonthYearFormatter).string(from: edited)
    }
}

@MainActor
extension Date {
    /// `referenceDate` is today: a list passes the day it holds, so its labels move on at midnight
    func chatListDateString(referenceDate: Date) -> String {
        let calendar = ChatDateFormatting.autoupdatingCalendar
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: self), to: calendar.startOfDay(for: referenceDate)).day ?? 0
        switch days {
        case 0: return ChatDateFormatting.timeOfDayFormatter.string(from: self)
        case 1: return String(localized: .chatDateYesterday)
        case 2 ..< 7: return ChatDateFormatting.shortWeekdayFormatter.string(from: self)
        default: return ChatDateFormatting.dayAndMonthFormatter.string(from: self)
        }
    }
}
