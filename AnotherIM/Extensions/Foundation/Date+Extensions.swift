import Foundation

extension Date {
    func chatListDateString() -> String {
        let formatter = DateFormatter()
        let calendar = Calendar.current

        if calendar.isDateInToday(self) {
            formatter.dateFormat = "HH:mm"
        } else if
            let daysDiff = calendar.dateComponents([.day], from: self, to: Date()).day,
            daysDiff < 7, daysDiff >= 0 {
            formatter.dateFormat = "E"
        } else {
            formatter.dateFormat = "dd.MM"
        }

        return formatter.string(from: self)
    }

    func chatDateString() -> String {
        let formatter = DateFormatter()
        let calendar = Calendar.current

        if calendar.isDateInToday(self) {
            return L10n.Chat.Date.today
        } else if calendar.isDate(self, equalTo: .now, toGranularity: .year) {
            formatter.dateFormat = "MMMM d"
        } else {
            formatter.dateFormat = "MMMM d, yyyy"
        }

        return formatter.string(from: self)
    }
}
