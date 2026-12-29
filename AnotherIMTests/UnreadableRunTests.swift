import Foundation
import XCTest
@testable import AnotherIM

/// A day's run of OMEMO messages this device could not read (libtacky's
/// `unreadable: run` row, anotherim-js views/unreadable-row.ts): read off
/// the wire with its counts, drawn as its own row, never grouped with an
/// author's bubbles, and a `message Removed` read as such.
final class UnreadableRunTests: XCTestCase {
    private let base: Int64 = 1_760_000_000_000_000

    private func text(_ offset: Int64, nick: String) -> TackyMessage {
        TackyMessage([
            "timestamp": .number(Double(base + offset)), "from_jid": .string("room@conf/\(nick)"), "nick": .string(nick),
            "content": ["type": "text", "body": "x"]
        ])
    }

    private func run(_ offset: Int64, notForUs: Int, crypto: Int) -> TackyMessage {
        TackyMessage([
            "timestamp": .number(Double(base + offset)), "from_jid": "room@conf/ann", "nick": "ann", "unreadable": "run",
            "encryption": "omemo",
            "content": [
                "type": "unreadable", "body": "3 messages cannot be read", "count": .number(Double(notForUs + crypto)),
                "not_for_us": .number(Double(notForUs)), "crypto": .number(Double(crypto)),
                "first_ts": .number(Double(base)), "last_ts": .number(Double(base + offset))
            ]
        ])
    }

    func testTheRunIsReadWithItsCounts() {
        let row = run(5, notForUs: 2, crypto: 1)
        XCTAssertTrue(row.isUnreadableRun)
        XCTAssertEqual(row.content?.type, .unreadable)
        XCTAssertEqual(row.content?.count, 3)
        XCTAssertEqual(row.content?.notForUs, 2)
        XCTAssertEqual(row.content?.crypto, 1)
        XCTAssertEqual(row.content?.firstTimestamp, base)
        XCTAssertEqual(row.content?.lastTimestamp, base + 5)
        XCTAssertFalse(text(1, nick: "ann").isUnreadableRun)
        let placeholder = TackyMessage(["timestamp": 1, "unreadable": "not_for_us", "content": ["type": "text", "body": "x"]])
        XCTAssertFalse(placeholder.isUnreadableRun, "a single live placeholder is a message row")
    }

    func testAMessageRefusedForItsSendersNewKeyIsAnUnreadRowInTheAppsWords() {
        let row = TackyMessage([
            "timestamp": 2, "unreadable": "key_changed", "content": ["type": "text", "body": "[OMEMO] Sender's identity key changed - possible MITM"]
        ])
        XCTAssertFalse(row.isUnreadableRun)
        XCTAssertEqual(row.body, TackyMessage.keyChangedWords)
        XCTAssertEqual(ChatMessagePreview.text(for: row, limit: 200), TackyMessage.keyChangedWords)
        XCTAssertEqual(ChatScreenLayout.firstUnread(in: [row], after: 1), 2)
    }

    func testAMessageTooLargeToReadIsAnUnreadRowInTheAppsWordsWithNoLock() {
        var fields: [String: JSONValue] = [
            "timestamp": 2, "from_jid": "ann@example.org", "encryption": "unreadable:too-large",
            "content": ["type": "text", "body": "[A message here was too large to be read.]"]
        ]
        let row = TackyMessage(.object(fields))
        XCTAssertTrue(row.isTooLarge)
        XCTAssertFalse(row.isEncrypted)
        XCTAssertFalse(row.isUnreadableRun)
        XCTAssertFalse(row.isNotice, "it keeps its sender and its time")
        XCTAssertEqual(row.body, "Message too large to show")
        XCTAssertEqual(ChatMessagePreview.text(for: row), "Message too large to show")
        XCTAssertEqual(ChatScreenLayout.firstUnread(in: [row], after: 1), 2)
        fields["retracted"] = true
        XCTAssertEqual(TackyMessage(.object(fields)).body, "")
    }

    func testAMessageWaitingForItsKeyIsAnUncountedRowInTheAppsWordsWithItsLock() {
        var fields: [String: JSONValue] = [
            "timestamp": 2, "from_jid": "ann@example.org", "encryption": "omemo", "unreadable": "sealed",
            "content": ["type": "text", "body": "[OMEMO] Waiting for the key of the sender's device"]
        ]
        let row = TackyMessage(.object(fields))
        XCTAssertTrue(row.isWaitingForKey)
        XCTAssertTrue(row.isEncrypted)
        XCTAssertFalse(row.isUnreadableRun)
        XCTAssertEqual(row.body, "Waiting for the key to this message")
        XCTAssertEqual(ChatMessagePreview.text(for: row), "Waiting for the key to this message")
        XCTAssertEqual(ChatPinsModel.preview(.stored(row)), "Waiting for the key to this message")
        XCTAssertNil(ChatScreenLayout.firstUnread(in: [row], after: 1))

        fields["unreadable"] = nil
        fields["content"] = ["type": "text", "body": "hi"]
        let opened = TackyMessage(.object(fields))
        XCTAssertNotEqual(row, opened)
        XCTAssertEqual(opened.body, "hi")
        XCTAssertFalse(opened.isStandIn)
        XCTAssertEqual(ChatScreenLayout.firstUnread(in: [opened], after: 1), 2)
    }

    func testAMessageReadAheadOfItsTurnHasNoWords() {
        let row = TackyMessage(["timestamp": 2, "encryption": "omemo", "unreadable": "sealed", "content": ["type": "text", "body": ""]])
        XCTAssertTrue(row.isSealed)
        XCTAssertFalse(row.isWaitingForKey)
        XCTAssertEqual(row.body, "")
        XCTAssertNil(ChatScreenLayout.firstUnread(in: [row], after: 1))
    }

    private func unopened(_ words: String, _ fields: [String: JSONValue] = [:]) -> TackyMessage {
        let row: [String: JSONValue] = ["timestamp": 2, "encryption": "omemo", "content": ["type": "text", "body": .string(words)]]
        return TackyMessage(.object(row.merging(fields) { $1 }))
    }

    func testAMessageThatDidNotOpenSaysWhyInTheAppsWords() {
        let said = [
            "[OMEMO] Message from a device the sender does not list":
                "Message not opened: it came from a device not on the sender’s list. Ask them if they sent it",
            "[OMEMO] Could not decrypt message: no key for this device yet": "Message not opened: its key didn’t come. Ask them to send it again",
            "[OMEMO] Could not decrypt message": "Message could not be opened. Ask them to send it again",
            "[OMEMO] Could not read message payload": "Message could not be opened. Ask them to send it again",
            "[OMEMO] Message refused: written for another conversation":
                "Message not opened: it doesn’t match this chat, its sender or the time. Ask them if they sent it"
        ]
        for (words, ours) in said {
            let row = unopened(words)
            XCTAssertEqual(row.body, ours)
            XCTAssertEqual(ChatMessagePreview.text(for: row, limit: 200), ours)
            XCTAssertTrue(row.isStandIn && row.isEncrypted)
            XCTAssertEqual(unopened(words, ["is_outgoing": true]).body, "Encrypted message this device can't read", "ours, from another device")
            XCTAssertEqual(ChatScreenLayout.firstUnread(in: [row], after: 1), 2)
        }
        let marked = [
            "not_for_us": "[OMEMO] Message not encrypted for this device", "crypto": "[OMEMO] Could not decrypt message",
            "unknown_sender": "[OMEMO] Could not decrypt message: the room did not say who sent it"
        ]
        for (reason, words) in marked {
            let row = unopened(words, ["unreadable": .string(reason)])
            XCTAssertEqual(row.body, "Encrypted message this device can't read")
            XCTAssertTrue(row.isStandIn)
        }
    }

    func testTheSameWordsWrittenBySomeoneStand() {
        let words = "[OMEMO] Could not decrypt message"
        XCTAssertEqual(unopened(words, ["encryption": ""]).body, words)
        XCTAssertFalse(unopened(words, ["encryption": ""]).isStandIn)
        XCTAssertEqual(unopened(words + ", he said").body, words + ", he said")
        XCTAssertEqual(unopened(words, ["encryption": "matrix", "unreadable": "crypto"]).body, words)
    }

    /// these rows are told by libtacky's words alone, so a libtacky that says it otherwise fails here
    func testLibtackysWordsAreTheOnesKnownHere() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("libtacky/tacky/xmpp")
        guard let omemo = try? String(contentsOf: root.appendingPathComponent("modules/omemo.tcl"), encoding: .utf8) else {
            throw XCTSkip("libtacky is not checked out here")
        }
        let start = try XCTUnwrap(omemo.range(of: "variable DECRYPT_FAILED {"))
        let end = try XCTUnwrap(omemo.range(of: "\n    }", range: start.upperBound ..< omemo.endIndex))
        let table = omemo[start.upperBound ..< end.lowerBound].split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        let words = try table.map { line in
            String(line[try XCTUnwrap(line.firstIndex(of: "{"))...].dropFirst().dropLast())
        }
        XCTAssertEqual(Set(words), Set(TackyMessage.Unopened.allCases.map(\.rawValue) + [TackyMessage.keyChangedBody]))
        XCTAssertTrue(omemo.contains("variable KEY_WAIT_TEXT {\(TackyMessage.waitingForKeyBody)}"))
        let limit = try String(contentsOf: root.appendingPathComponent("msglimit.tcl"), encoding: .utf8)
        XCTAssertTrue(limit.replacingOccurrences(of: "\\", with: "").contains(TackyMessage.tooLargeBody))
    }

    func testAQuoteOfWhatIsNotHereIsInTheAppsWords() {
        func quote(_ words: String) -> String {
            TackyMessage(["timestamp": 3, "reply_body": .string(words), "content": ["type": "text", "body": "x"]]).quotedWords
        }
        XCTAssertEqual(quote("[OMEMO] Waiting for the key of the sender's device"), "Waiting for the key to this message")
        XCTAssertEqual(quote("[A message here was too large to be read.]"), "Message too large to show")
        XCTAssertEqual(quote("[OMEMO] Sender's identity key changed - possible MITM"), TackyMessage.keyChangedWords)
        for unopened in TackyMessage.Unopened.allCases {
            XCTAssertEqual(quote(unopened.rawValue), "Encrypted message this device can't read")
        }
        XCTAssertEqual(quote("[OMEMO] is a protocol"), "[OMEMO] is a protocol")
    }

    func testACountMissingIsTheSumOfItsParts() {
        let row = TackyMessage(["timestamp": 1, "content": ["type": "unreadable", "not_for_us": 4, "crypto": 2]])
        XCTAssertEqual(row.content?.count, 6)
    }

    func testTheRunIsItsOwnRowAndBreaksAnAuthorsRun() {
        let items = ChatScreenLayout.buildItems([text(1, nick: "ann"), run(2, notForUs: 3, crypto: 0), text(3, nick: "ann")], isGroupChat: true)
        let kinds = items.map { item -> String in
            switch item {
            case .message: return "message"
            case .unreadableRun: return "run"
            case .notice: return "notice"
            case .daySeparator: return "day"
            case .newMessages: return "new"
            case .unreadableAbove: return "above"
            }
        }
        XCTAssertEqual(kinds, ["day", "message", "run", "message"])
        XCTAssertEqual(items[2].id, ChatScreenItem.messageID(base + 2), "keyed as a message, so a scroll can land on it")
        let names = items.compactMap { if case .message(let container) = $0 { return container.config.showsSenderName } else { return nil } }
        XCTAssertEqual(names, [true, true], "the author is named again after the run")
    }

    @MainActor
    func testThePillSaysHowManyAndHowManyFailed() {
        XCTAssertFalse(ChatUnreadableRunRow.text(count: 3, crypto: 0).isEmpty)
        let both = ChatUnreadableRunRow.text(count: 3, crypto: 1)
        XCTAssertTrue(both.contains("3"))
        XCTAssertTrue(both.contains("1"))
    }

    func testAnOmemoSessionNoticeIsItsOwnRow() {
        let notice = TackyMessage([
            "timestamp": .number(Double(base + 2)), "from_jid": "",
            "content": [
                "type": "omemo_session", "jid": "ann@x", "device": 1234, "profile": "legacy", "direction": "out",
                "body": "OMEMO 0.3 session with ann@x's device 1234"
            ]
        ])
        XCTAssertEqual(notice.content?.type, .omemoSession)
        XCTAssertTrue(notice.isNotice)
        XCTAssertFalse(notice.isUnreadableRun)
        let items = ChatScreenLayout.buildItems([text(1, nick: "ann"), notice, text(3, nick: "ann")], isGroupChat: true)
        guard items.count == 4, case .notice(let row) = items[2] else {
            return XCTFail("not a row of its own: \(items.map(\.id))")
        }
        XCTAssertEqual(row.text, "OMEMO 0.3 session with ann@x's device 1234")
        XCTAssertEqual(items[2].id, ChatScreenItem.messageID(base + 2))
    }

    func testRemovedIsReadAsARowLeaving() {
        let event = TackyEvent(module: "message", name: "<Removed>", args: ["acc": "me@x", "jid": "room@conf?join", "timestamp": .number(Double(base))])
        guard case .messageRemoved(let jid, let timestamp) = XMPPEvent(event).kind else {
            return XCTFail("not read as a removed row")
        }
        XCTAssertEqual(jid, "room@conf?join")
        XCTAssertEqual(timestamp, base)
    }
}
