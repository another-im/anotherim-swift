import Foundation
import XCTest
@testable import AnotherIM

/// The delivery ticks, the one read eye and the avatars beside the rows,
/// after anotherim-js (message-row.ts `deliveryStatus` and `newestRead`,
/// chat-list.ts `tickStatus`, chat-view.ts `runEnd`).
final class MessageRowMarksTests: XCTestCase {
    private let base: Int64 = 1_760_000_000_000_000

    private func row(
        _ offset: Int64,
        outgoing: Bool = true,
        from: String = "ann@example.org",
        server: String = "",
        remote: String = "",
        content: JSONValue = ["type": "text", "body": "x"]
    ) -> TackyMessage {
        TackyMessage([
            "timestamp": .number(Double(base + offset)), "is_outgoing": .bool(outgoing),
            "from_jid": .string(outgoing ? "me@example.org" : from),
            "server_status": .string(server), "remote_status": .string(remote), "content": content
        ])
    }

    private func configs(_ items: [ChatScreenItem]) -> [ChatMessageContainerItem.Config] {
        items.compactMap { if case .message(let container) = $0 { return container.config } else { return nil } }
    }

    // MARK: - Ticks

    func testTheServersEmptyWordIsItHasIt() {
        XCTAssertEqual(MessageDelivery(serverStatus: "", remoteStatus: ""), .sent)
        XCTAssertEqual(MessageDelivery(serverStatus: "sent", remoteStatus: ""), .sent)
        XCTAssertEqual(MessageDelivery(serverStatus: "pending", remoteStatus: ""), .sending)
        XCTAssertEqual(MessageDelivery(serverStatus: "uploading", remoteStatus: ""), .sending)
        XCTAssertEqual(MessageDelivery(serverStatus: "scheduled", remoteStatus: ""), .sending)
        XCTAssertEqual(MessageDelivery(serverStatus: "failed", remoteStatus: "read"), .failed, "a failed send is never read")
    }

    func testThePeersWordOutranksTheServers() {
        XCTAssertEqual(MessageDelivery(serverStatus: "", remoteStatus: "delivered"), .delivered)
        XCTAssertEqual(MessageDelivery(serverStatus: "", remoteStatus: "read"), .read)
        XCTAssertEqual(MessageDelivery(serverStatus: "pending", remoteStatus: "read"), .sending, "not read before the server has it")
    }

    func testOnlyOurOwnSaidRowsCarryATick() {
        XCTAssertNil(MessageDelivery.of(row(1, outgoing: false)))
        XCTAssertNil(MessageDelivery.of(row(1, content: ["type": "call"])), "a call's record has no tick")
        let gone = TackyMessage(["timestamp": 1, "is_outgoing": true, "retracted": true])
        XCTAssertNil(MessageDelivery.of(gone))
        XCTAssertEqual(MessageDelivery.of(row(1, remote: "delivered")), .delivered)
    }

    // MARK: - The read eye

    func testTheEyeIsOnTheNewestReadRowAlone() {
        let messages = [row(1, remote: "read"), row(2, remote: "read"), row(3, remote: "delivered"), row(4, outgoing: false)]
        let items = ChatScreenLayout.buildItems(messages)
        XCTAssertEqual(ChatRowMarks.newestRead(in: items), base + 2)
        var marks = ChatRowMarks()
        marks.set(items: items)
        XCTAssertEqual(configs(marks.rows).map(\.isReadHere), [false, true, false, false])
    }

    func testAFailedSendIsNotReadBecauseALaterOneWas() {
        let items = ChatScreenLayout.buildItems([row(1, remote: "read"), row(2, server: "failed", remote: "read")])
        XCTAssertEqual(ChatRowMarks.newestRead(in: items), base + 1)
    }

    func testNoEyeWhileTheWindowFallsShortOfTheNewest() {
        var marks = ChatRowMarks()
        marks.set(items: ChatScreenLayout.buildItems([row(1, remote: "read")]))
        XCTAssertEqual(configs(marks.rows).map(\.isReadHere), [true])
        marks.set(atTail: false)
        XCTAssertEqual(configs(marks.rows).map(\.isReadHere), [false], "a newer read row may lie past the window")
        marks.set(atTail: true)
        XCTAssertEqual(configs(marks.rows).map(\.isReadHere), [true])
    }

    // MARK: - Avatars

    func testAOneToOneChatHasAPictureAtTheFootOfEachRun() {
        let messages = [row(1, outgoing: false), row(2, outgoing: false), row(3), row(4), row(5, outgoing: false)]
        let rows = configs(ChatScreenLayout.buildItems(messages))
        XCTAssertEqual(rows.map(\.showsAvatar), [false, true, false, true, true])
        XCTAssertTrue(rows.allSatisfy(\.reservesAvatarSpace), "the gutter on every row, so the run's bubbles line up")
    }

    func testACallEndsTheRunAndKeepsItsGutterEmpty() {
        let messages = [row(1, outgoing: false), row(2, outgoing: false, content: ["type": "call"]), row(3, outgoing: false)]
        let rows = configs(ChatScreenLayout.buildItems(messages))
        XCTAssertEqual(rows.map(\.showsAvatar), [true, false, true])
    }

    // MARK: - Reactions

    func testReactionKindsComeMostGivenFirst() {
        let reactions = TackyReaction.parse([
            "👍": ["reactors": ["a", "b"]], "❤️": ["reactors": ["c", "d", "e"]],
            "😂": ["reactors": ["f", "g"], "mine": true], "🙈": ["reactors": []]
        ])
        let kinds = ChatReactionKind.kinds(reactions)
        XCTAssertEqual(kinds.map(\.emoji), ["❤️", "👍", "😂"], "an even count by the emoji; a kind nobody gave is left out")
        XCTAssertEqual(kinds.map(\.count), [3, 2, 2])
        XCTAssertEqual(kinds.map(\.mine), [false, false, true])
        let onlyOurs = TackyReaction.parse(["👀": ["reactors": [], "mine": true]])
        XCTAssertEqual(ChatReactionKind.kinds(onlyOurs), [ChatReactionKind(emoji: "👀", count: 1, mine: true)])
    }
}
