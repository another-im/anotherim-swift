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
