import Foundation
import XCTest
@testable import AnotherIM

/// A chat read message by message asks the notification centre once in a while, not at each message (audit R12).
@MainActor
final class NotificationWithdrawalTests: XCTestCase {
    override func setUp() async throws {
        ChatNotificationWithdrawal.forget()
    }

    func testAThreadClearedLatelyIsNotLookedUpAgainUntilItsQuietEnds() {
        let now = Date()
        XCTAssertEqual(ChatNotificationWithdrawal.due(["a"], at: now), ["a"])
        XCTAssertEqual(ChatNotificationWithdrawal.due(["a", "b"], at: now.addingTimeInterval(5)), ["b"])
        XCTAssertEqual(ChatNotificationWithdrawal.due(["a"], at: now.addingTimeInterval(ChatNotificationWithdrawal.quiet)), ["a"])
        ChatNotificationWithdrawal.forget()
        XCTAssertEqual(ChatNotificationWithdrawal.due(["b"], at: now.addingTimeInterval(6)), ["b"], "a return to the app forgets")
    }
}
