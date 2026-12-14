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
    func chatListDateString(referenceDate: Date = .now) -> String {
        let calendar = ChatDateFormatting.autoupdatingCalendar

        if calendar.isDateInToday(self) {
            return ChatDateFormatting.timeOfDayFormatter.string(from: self)
        }

        if calendar.isDateInYesterday(self) {
            return String(localized: .chatDateYesterday)
        }

        let startOfThisDate = calendar.startOfDay(for: self)
        let startOfReferenceDate = calendar.startOfDay(for: referenceDate)
        let dayDifference = calendar.dateComponents([.day], from: startOfThisDate, to: startOfReferenceDate).day ?? 0

        if (0 ..< 7).contains(dayDifference) {
            return ChatDateFormatting.shortWeekdayFormatter.string(from: self)
        }

        return ChatDateFormatting.dayAndMonthFormatter.string(from: self)
    }
}
