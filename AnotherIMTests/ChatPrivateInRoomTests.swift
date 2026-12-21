import Foundation
import XCTest
@testable import AnotherIM

/// A room's private message, `room@service/nick`: a chat of its own, opened from its row
@MainActor
final class ChatPrivateInRoomTests: XCTestCase {
    private let owner = try! BareJID("me@example.org") // swiftlint:disable:this force_try
    private let room = try! BareJID("patrol@muc.example.org") // swiftlint:disable:this force_try

    private func row(_ jid: String, _ extra: [String: JSONValue] = [:]) -> ChatEntry {
        var object: [String: JSONValue] = ["jid": .string(jid), "kind": "chat", "source": "free"]
        object.merge(extra) { $1 }
        return ChatEntry(.object(object))
    }

    private var kettle: ChatEntry {
        row("patrol@muc.example.org/Kettle", ["pm": true, "room": "patrol@muc.example.org?join", "nick": "Kettle"])
    }

    func testARowOfAPrivateMessageNamesItsRoom() {
        XCTAssertEqual(kettle.privateRoom, room)
        XCTAssertEqual(row("patrol@muc.example.org/Kettle").privateRoom, room, "by the address alone")
        XCTAssertNil(row("patrol@muc.example.org?join", ["kind": "muc", "groupchat": true]).privateRoom)
        XCTAssertNil(row("ann@example.org").privateRoom)
        XCTAssertNil(row("ann@example.org/phone", ["kind": "secret"]).privateRoom)
    }

    func testItsChatIsTheOccupantNotTheRoom() async throws {
        let env = AppEnvironment.makeForTesting(transport: FakeTransport())
        let chat = ChatViewModel(appEnv: env, owner: owner, peer: room, entry: kettle, displayName: "Kettle")
        XCTAssertTrue(chat.isPrivateInRoom)
        XCTAssertFalse(chat.isGroupChat)
        XCTAssertNil(chat.room)
        XCTAssertEqual(chat.privateRoom?.room, room, "its room, for the member card and the picture")
        XCTAssertEqual(chat.privateNick, "Kettle")
        XCTAssertEqual(chat.privateRoomName, "patrol")
        XCTAssertEqual(chat.chatJID, "patrol@muc.example.org/Kettle")
        XCTAssertEqual(chat.title, "Kettle")
        XCTAssertFalse(chat.supportsOMEMO)
        XCTAssertNil(chat.subscriptionStanding, "no contact request in its place")
    }

    func testThePaneTellsItFromItsRoom() {
        let env = AppEnvironment.makeForTesting(transport: FakeTransport())
        let pane = ChatPane()
        let roomChat = ChatViewModel(appEnv: env, owner: owner, peer: room, isRoom: true)
        pane.show(roomChat)
        let pmChat = ChatViewModel(appEnv: env, owner: owner, peer: room, entry: kettle)
        pane.show(pmChat)
        XCTAssertTrue(pane.chat === pmChat)
        XCTAssertFalse(pane.isShowing(owner: owner, peer: room), "the room's row opens the room")
        pane.show(ChatViewModel(appEnv: env, owner: owner, peer: room, entry: kettle))
        XCTAssertTrue(pane.chat === pmChat, "the same private message kept")
        pane.close()
    }

    func testTheListMarksTheRowOfTheChatShown() {
        let env = AppEnvironment.makeForTesting(transport: FakeTransport())
        let pane = ChatPane()
        let roomRow = ChatListItem(owner: owner, entry: row("patrol@muc.example.org?join", ["kind": "muc", "groupchat": true]))
        let kettleRow = ChatListItem(owner: owner, entry: kettle)
        let samovarRow = ChatListItem(owner: owner, entry: row("patrol@muc.example.org/Samovar", ["pm": true]))
        let rows = [roomRow, kettleRow, samovarRow]
        XCTAssertEqual(rows.map(pane.isShowing), [false, false, false])
        pane.show(ChatViewModel(appEnv: env, owner: owner, peer: room, entry: kettle))
        XCTAssertEqual(rows.map(pane.isShowing), [false, true, false])
        pane.show(ChatViewModel(appEnv: env, owner: owner, peer: room, isRoom: true))
        XCTAssertEqual(rows.map(pane.isShowing), [true, false, false])
        pane.close()
    }

    // MARK: Started from the room

    func testOneStartedFromTheRoomIsAPrivateChatBeforeItHasARow() {
        let entry = ChatEntry.privateMessage(room: room, nick: "Kettle", roomName: "Etc patrol")
        XCTAssertEqual(entry.jid, "patrol@muc.example.org/Kettle")
        XCTAssertTrue(entry.isPrivateInRoom)
        XCTAssertFalse(entry.isRoom)
        XCTAssertEqual(entry.privateRoom, room)
        XCTAssertEqual(entry.privateNick, "Kettle")
        XCTAssertEqual(entry.privateRoomName, "Etc patrol")
        XCTAssertEqual(row("patrol@muc.example.org/Kettle").privateNick, "Kettle", "the nick from the address")
        XCTAssertEqual(row("patrol@muc.example.org/Kettle").privateRoomName, "patrol", "the room's local part with no name")
    }

    func testTheHeaderNamesTheRoomItCameThrough() {
        let line = ChatHeaderLine.privateMessage(room: "Etc patrol")
        XCTAssertEqual(line.text, "Private message in Etc patrol")
        XCTAssertEqual(line.style, .plain)
        XCTAssertNil(line.dotTone)
    }

    func testOnlyARoomsOccupantAddressMakesOne() {
        XCTAssertEqual(ChatEntry.privateMessage(jid: "patrol@muc.example.org/Kettle")?.privateRoom, room)
        XCTAssertNil(ChatEntry.privateMessage(jid: "patrol@muc.example.org?join"))
        XCTAssertNil(ChatEntry.privateMessage(jid: "ann@example.org"))
        XCTAssertNil(ChatEntry.privateMessage(jid: "muc.example.org/notice"), "a domain's resource is no room's occupant")
        XCTAssertNil(ChatEntry.privateMessage(jid: "patrol@muc.example.org/"))
    }

    func testTheChatHearsItsOccupantsNewNick() {
        let moved = XMPPEvent(TackyEvent(module: "chatlist", name: "Moved", args: [
            "acc": "me@example.org", "from": "patrol@muc.example.org/Kettle", "to": "patrol@muc.example.org/Samovar"
        ]))
        XCTAssertTrue(ChatViewModel.wants(moved, owner: owner, chatJID: "patrol@muc.example.org/Kettle"))
        XCTAssertFalse(ChatViewModel.wants(moved, owner: owner, chatJID: "patrol@muc.example.org/Ladle"))
    }
}
