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
}
