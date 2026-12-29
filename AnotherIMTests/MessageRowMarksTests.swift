import Foundation
import XCTest
@testable import AnotherIM

/// The delivery ticks and the avatars beside the rows, after anotherim-js
/// (message-row.ts `deliveryStatus`, chat-list.ts `tickStatus`, chat-view.ts
/// `runEnd`). Who read a row is ChatReadersTests'; no row wears an eye.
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

    /// a reaction that came in the clear on an encrypted message: its kind says whose, the menus name them, VoiceOver tells
    @MainActor
    func testAReactionInTheClearIsToldOf() {
        let kinds = ChatReactionKind.kinds(TackyReaction.parse([
            "👍": ["reactors": ["ann", "reed"], "unsealed": ["ann", "reed"]], "❤️": ["reactors": ["me", "ann", "bob"], "mine": true, "unsealed": ["ann", "me"]],
            "😂": ["reactors": ["bob"]]
        ]))
        XCTAssertEqual(kinds.map(\.emoji), ["❤️", "👍", "😂"])
        XCTAssertEqual(kinds.map(\.unsealed), [["ann", "me"], ["ann", "reed"], []])
        XCTAssertEqual(kinds.map(\.spoken), ["❤️ 3, not end-to-end encrypted", "👍 2, not end-to-end encrypted", "😂 1"])

        let names = ["ann": "Ann", "reed": "Reed", "bob": "Bob", "me": String(localized: .chatMessageYou)]
        let view = ChatReactions(kinds: kinds, canReact: true, tint: .primary, onReact: { _ in }, reactorName: { names[$0] ?? $0 })
        func notes(_ entries: [KitMenuEntry]) -> [String] {
            entries.compactMap { if case .note(_, let text) = $0 { text } else { nil } }
        }
        XCTAssertEqual(notes(view.kindEntries(kinds[0])), ["You, Ann, Bob", "Not end-to-end encrypted: You, Ann"])
        XCTAssertEqual(notes(view.kindEntries(kinds[1])), ["Ann, Reed", "Not end-to-end encrypted: Ann, Reed"])
        XCTAssertEqual(notes(view.kindEntries(kinds[2])), ["Bob"])
        XCTAssertEqual(notes(view.foldedEntries), ["Not end-to-end encrypted: You, Ann, Reed"], "each once")
    }
}
