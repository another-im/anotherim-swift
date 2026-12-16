import XCTest
@testable import AnotherIM

/// A logged call's words, mark and line (anotherim-js views.test.ts
/// `<aim-call-log-row>`), the side it takes, and when its telephone rings.
@MainActor
final class ChatCallLogRowTests: XCTestCase {
    private func log(_ state: String, _ direction: String, video: Bool = false, millis: Int = 0) -> TackyCallLog {
        TackyCallLog(TackyMessageContent(.object([
            "type": "call", "state": .string(state), "direction": .string(direction), "video": .bool(video), "duration_ms": .number(Double(millis)), "sid": "s"
        ])))
    }

    func testTitlesSayWhichWayAConnectedCallWentElseWhatBecameOfIt() {
        XCTAssertEqual(log("ended", "out").title, "Outgoing call")
        XCTAssertEqual(log("ended", "in").title, "Incoming call")
        XCTAssertEqual(log("ended", "out", video: true).title, "Outgoing video call")
        XCTAssertEqual(log("ended", "in", video: true).title, "Incoming video call")
        XCTAssertEqual(log("missed", "in").title, "Missed call")
        XCTAssertEqual(log("missed", "in", video: true).title, "Missed video call")
        XCTAssertEqual(log("declined", "in").title, "Declined call")
        XCTAssertEqual(log("declined", "out", video: true).title, "Declined video call")
        XCTAssertEqual(log("unanswered", "out").title, "Cancelled call")
        XCTAssertEqual(log("unanswered", "out", video: true).title, "Cancelled video call")
        XCTAssertEqual(log("failed", "out").title, "Failed call")
        XCTAssertEqual(log("failed", "in", video: true).title, "Failed video call")
        XCTAssertEqual(log("other_device", "in").title, "Answered on another device")
    }

    func testTheArrowIsGreenForACallThatHappenedAndRedForOneThatDidNot() {
        XCTAssertEqual(log("ended", "out").tone, .good)
        XCTAssertEqual(log("ended", "in").tone, .good)
        XCTAssertEqual(log("other_device", "in").tone, .good)
        for state in ["missed", "declined", "unanswered", "failed"] {
            XCTAssertEqual(log(state, "in").tone, .bad, state)
        }
    }

    func testTheTimeIsFollowedByTheLengthOnlyForACallThatConnected() {
        let date = Date(timeIntervalSince1970: 1_790_000_000)
        let time = ChatDateFormatting.timeOfDayFormatter.string(from: date)
        XCTAssertEqual(log("ended", "out", millis: 17 * 60_000 + 5000).detail(at: date), "\(time), 17 minutes")
        XCTAssertEqual(log("ended", "in", millis: 42000).detail(at: date), "\(time), 42 seconds")
        XCTAssertEqual(log("ended", "in").detail(at: date), time)
        XCTAssertEqual(log("missed", "in").detail(at: date), time)
        XCTAssertEqual(log("declined", "out", millis: 5000).detail(at: date), time)
        XCTAssertEqual(log("ended", "out", millis: 125_000).text(at: date), "Outgoing call\n\(time), 2 minutes")
    }

    func testTheLengthIsSecondsUnderAMinuteAndWholeMinutesAfter() {
        XCTAssertEqual(log("ended", "in", millis: 400).span, "")
        XCTAssertEqual(log("ended", "in", millis: 1000).span, "1 second")
        XCTAssertEqual(log("ended", "in", millis: 12000).span, "12 seconds")
        XCTAssertEqual(log("ended", "in", millis: 60000).span, "1 minute")
        XCTAssertEqual(log("ended", "in", millis: 17 * 60_000 + 12000).span, "17 minutes")
        XCTAssertEqual(log("ended", "in", millis: 3_900_000).span, "65 minutes")
    }

    func testTheTelephoneRingsBackAsAVoiceCallWhateverTheCallWas() {
        XCTAssertEqual(log("declined", "in").callBackLabel, "Call")
        XCTAssertEqual(log("missed", "in", video: true).callBackLabel, "Call")
        XCTAssertEqual(log("missed", "in", video: true).title, "Missed video call", "the row still says what the call was")
    }

    /// `is_outgoing` is false on every logged call: the direction picks the side.
    func testOurCallTakesOurSide() throws {
        let row = TackyMessage(.object([
            "timestamp": 1_000_000, "jid": "peer@example.org", "is_outgoing": false,
            "content": ["type": "call", "state": "unanswered", "direction": "out", "sid": "s"]
        ]))
        XCTAssertEqual(row.call?.outgoing, true)
        XCTAssertFalse(row.isOutgoing)
        let items = ChatScreenLayout.buildItems([row], isGroupChat: false, highlightedTimestamp: nil)
        guard case .message(let container) = try XCTUnwrap(items.last) else { return XCTFail("no row") }
        XCTAssertFalse(container.config.showsAvatar)
    }

    func testTheTelephoneRingsOnlyWhereTheContactCanTakeACallAndIsReachable() {
        var rung = 0
        let back = ChatCallBack { rung += 1 }
        XCTAssertFalse(back.isShown)
        back.ring()
        XCTAssertEqual(rung, 0)

        // Callable, but offline: there, and greyed.
        back.update(shown: true, ready: false)
        XCTAssertTrue(back.isShown)
        XCTAssertFalse(back.canStart)
        back.ring()
        XCTAssertEqual(rung, 0)

        back.update(shown: true, ready: true)
        XCTAssertTrue(back.canStart)
        back.ring()
        back.ring()
        XCTAssertEqual(rung, 2)

        back.update(shown: false, ready: true)
        XCTAssertFalse(back.isShown)
        XCTAssertFalse(back.canStart)
    }
}
