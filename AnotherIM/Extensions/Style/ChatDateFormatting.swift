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

    static var autoupdatingTimeZone: TimeZone {
        .autoupdatingCurrent
    }

    static let timeOfDayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = autoupdatingLocale
        formatter.timeZone = autoupdatingTimeZone
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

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
        formatter.dateFormat = "dd.MM"
        return formatter
    }()

    static let headerSameYearFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = autoupdatingLocale
        formatter.timeZone = autoupdatingTimeZone
        formatter.dateFormat = "MMMM d"
        return formatter
    }()

    static let headerDifferentYearFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = autoupdatingLocale
        formatter.timeZone = autoupdatingTimeZone
        formatter.dateFormat = "MMMM d, yyyy"
        return formatter
    }()

    static func dateFromServerTimestamp(_ timestamp: Int64) -> Date {
        let seconds: TimeInterval = timestamp > 50_000_000_000
            ? TimeInterval(timestamp) / 1000.0
            : TimeInterval(timestamp)
        return Date(timeIntervalSince1970: seconds)
    }

    static func chatBubbleTimeString(for timestamp: Int64) -> String {
        let time = ChatDateFormatting.dateFromServerTimestamp(timestamp)
        return ChatDateFormatting.timeOfDayFormatter.string(from: time)
    }
}

@MainActor
extension Date {
    func chatHeaderDateString(referenceDate: Date = .now) -> String {
        let calendar = ChatDateFormatting.autoupdatingCalendar

        if calendar.isDateInToday(self) {
            return String(localized: .chatDateToday)
        }

        if calendar.isDateInYesterday(self) {
            return String(localized: .chatDateYesterday)
        }

        if calendar.isDate(self, equalTo: referenceDate, toGranularity: .year) {
            return ChatDateFormatting.headerSameYearFormatter.string(from: self)
        }

        return ChatDateFormatting.headerDifferentYearFormatter.string(from: self)
    }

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
