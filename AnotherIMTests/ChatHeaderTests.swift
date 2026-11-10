import XCTest
@testable import AnotherIM

// The chat header's line under the name, its presence dot and its padlock
// (ChatHeader.swift, after anotherim-js views/chat-view.ts `#header`).
final class ChatHeaderTests: XCTestCase {
    private let online = PersonLine.make(show: "available", status: "", idleSince: 0)
    private let offline = PersonLine.make(show: "offline", status: "", idleSince: 0)
    private let busy = PersonLine.make(show: "dnd", status: "In a meeting", idleSince: 0)

    func testAContactsLineIsTheirPresenceWithTheDotOnTheNameLine() {
        let line = ChatHeaderLine.contact(presence: busy, isTyping: false, isBlocked: false)
        XCTAssertEqual(line.text, "In a meeting")
        XCTAssertEqual(line.style, .plain)
        XCTAssertEqual(line.dotTone, "dnd")
    }

    func testOfflineHasNoDot() {
        let line = ChatHeaderLine.contact(presence: offline, isTyping: false, isBlocked: false)
        XCTAssertEqual(line.text, offline.text)
        XCTAssertNil(line.dotTone)
    }

    func testTypingTakesTheLineInTheAccentAndKeepsTheDot() {
        let line = ChatHeaderLine.contact(presence: online, isTyping: true, isBlocked: false)
        XCTAssertEqual(line.style, .typing)
        XCTAssertEqual(line.text, String(localized: .chatStatusComposing))
        XCTAssertEqual(line.dotTone, online.tone)
    }

    func testBlockedOutranksTypingAndDropsTheDot() {
        let line = ChatHeaderLine.contact(presence: online, isTyping: true, isBlocked: true)
        XCTAssertEqual(line.style, .alert)
        XCTAssertEqual(line.text, String(localized: "Chat.status.blocked"))
        XCTAssertNil(line.dotTone)
    }

    func testARoomsLineIsItsSubtitleInTheAccentWhileAnyoneTypes() {
        let quiet = ChatHeaderLine.room(subtitle: "5 online", typists: [])
        XCTAssertEqual(quiet, ChatHeaderLine(text: "5 online", style: .plain, dotTone: nil))
        let typing = ChatHeaderLine.room(subtitle: "alice is typing…", typists: ["alice"])
        XCTAssertEqual(typing.style, .typing)
        XCTAssertNil(typing.dotTone)
    }

    func testAOneToOnePadlockFollowsTheSecurityLine() {
        XCTAssertNil(ChatHeaderPadlock(security: nil))
        XCTAssertNil(ChatHeaderPadlock(security: .loading))
        XCTAssertEqual(ChatHeaderPadlock(security: .encrypted), .encrypted)
        XCTAssertEqual(ChatHeaderPadlock(security: .review), .review)
        XCTAssertEqual(ChatHeaderPadlock(security: .noDevices), .noDevices)
        XCTAssertEqual(ChatHeaderPadlock(security: .disabled), .off)
    }

    func testARoomPadlockFollowsItsSwitch() {
        XCTAssertNil(ChatHeaderPadlock(roomSwitch: nil))
        XCTAssertEqual(ChatHeaderPadlock(roomSwitch: true), .encrypted)
        XCTAssertEqual(ChatHeaderPadlock(roomSwitch: false), .off)
    }

    func testOnlyWhatGivesSomethingUpWearsTheWarning() {
        XCTAssertNil(ChatHeaderPadlock.encrypted.tint)
        XCTAssertNotNil(ChatHeaderPadlock.off.tint)
        XCTAssertNotNil(ChatHeaderPadlock.review.tint)
        XCTAssertEqual(ChatHeaderPadlock.encrypted.systemImage, "lock.fill")
        XCTAssertEqual(ChatHeaderPadlock.off.systemImage, "lock.open")
    }
}
