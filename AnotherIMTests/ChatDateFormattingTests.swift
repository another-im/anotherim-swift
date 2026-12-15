import XCTest
@testable import AnotherIM

/// A chat's times follow the locale's 12- or 24-hour clock, not a fixed HH:mm.
final class ChatDateFormattingTests: XCTestCase {
    private func time(_ locale: String) -> String {
        let formatter = ChatDateFormatting.timeOfDayFormatter(locale: Locale(identifier: locale))
        formatter.timeZone = TimeZone(identifier: "UTC")
        // 14:05 UTC.
        return formatter.string(from: Date(timeIntervalSince1970: 14 * 3600 + 5 * 60))
    }

    func testTheClockIsTheLocales() {
        XCTAssertEqual(time("en_GB"), "14:05")
        XCTAssertEqual(time("de_DE"), "14:05")
        let american = time("en_US")
        XCTAssertTrue(american.hasPrefix("2:05"), american)
        XCTAssertTrue(american.hasSuffix("PM"), american)
    }

    @MainActor func testACorrectionIsTimedOnTheMessagesDayAndDatedOnAnother() throws {
        let calendar = ChatDateFormatting.autoupdatingCalendar
        let sent = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 13, hour: 12)))
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 20)))
        let sameDay = sent.addingTimeInterval(3600)
        XCTAssertEqual(ChatDateFormatting.editedWhen(sameDay, message: sent, now: now), ChatDateFormatting.timeOfDayFormatter.string(from: sameDay))
        let nextDay = sent.addingTimeInterval(86_400)
        XCTAssertEqual(ChatDateFormatting.editedWhen(nextDay, message: sent, now: now), ChatDateFormatting.dayAndMonthFormatter.string(from: nextDay))
        let nextYear = try XCTUnwrap(calendar.date(from: DateComponents(year: 2027, month: 1, day: 2)))
        XCTAssertEqual(ChatDateFormatting.editedWhen(nextYear, message: sent, now: nextYear), ChatDateFormatting.dayMonthYearFormatter.string(from: nextYear))
        XCTAssertEqual(
            ChatDateFormatting.editedWhen(nextDay, message: sent, now: nextYear), ChatDateFormatting.dayMonthYearFormatter.string(from: nextDay),
            "a year gone by is said"
        )
    }

    @MainActor func testTheListsLabelMovesOnAtMidnight() throws {
        let calendar = ChatDateFormatting.autoupdatingCalendar
        let sent = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 14, hour: 22, minute: 50)))
        let today = calendar.startOfDay(for: sent)
        let tomorrow = try XCTUnwrap(calendar.date(byAdding: .day, value: 1, to: today))
        XCTAssertEqual(sent.chatListDateString(referenceDate: today), ChatDateFormatting.timeOfDayFormatter.string(from: sent))
        XCTAssertEqual(sent.chatListDateString(referenceDate: tomorrow), String(localized: .chatDateYesterday))
        let item = ChatListItem(owner: try BareJID("me@example.org"), entry: ChatEntry(["jid": "ann@example.org"]))
        XCTAssertNotEqual(ChatListRowModel(item: item, today: today), ChatListRowModel(item: item, today: tomorrow), "a new day draws the row again")
    }
}
