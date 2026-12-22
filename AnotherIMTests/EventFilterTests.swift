import Combine
import Foundation
import XCTest
@testable import AnotherIM

/// Each subscriber of the runtime is handed only the events its `handle`
/// acts on, picked on the runtime before they are queued for the main
/// actor (`XMPPRuntime.events(where:)`): a catch-up is hundreds of presence,
/// OMEMO and chat list events, and every screen listening woke for each.
/// And a picture observed per pair: an `avatar Update` redraws the views of
/// its pair alone (web's avatars.ts).
@MainActor
final class EventFilterTests: XCTestCase {
    private let owner = try! BareJID("me@example.org") // swiftlint:disable:this force_try
    private let peer = try! BareJID("ann@example.org") // swiftlint:disable:this force_try

    private func event(_ module: String, _ name: String, _ args: TackyArgs = [:]) -> XMPPEvent {
        var all: TackyArgs = ["acc": "me@example.org", "jid": "ann@example.org"]
        all.merge(args) { _, new in new }
        return XMPPEvent(TackyEvent(module: module, name: name, args: .object(all)))
    }

    func testTheCallsTakeTheirOwnEventsAndTheSessionComingUp() {
        XCTAssertTrue(CallsModel.wants(event("calls", "Incoming")))
        XCTAssertTrue(CallsModel.wants(event("media", "HostCommand", ["op": "createPeer"])))
        XCTAssertTrue(CallsModel.wants(event("conn", "State", ["state": "connected"])))
        XCTAssertFalse(CallsModel.wants(event("conn", "State", ["state": "connecting"])))
        XCTAssertFalse(CallsModel.wants(event("presence", "Changed")))
        XCTAssertFalse(CallsModel.wants(event("chatlist", "Item")))
    }

    func testTheAvatarsTakeTheirOwnEvents() {
        XCTAssertTrue(AvatarService.wants(event("avatar", "Update", ["hash": "abc"])))
        XCTAssertTrue(AvatarService.wants(event("account", "Removed")))
        XCTAssertFalse(AvatarService.wants(event("presence", "Changed")))
        XCTAssertFalse(AvatarService.wants(event("message", "New")))
    }

    func testTheBlockListTakesItsChangesAndTheSession() {
        XCTAssertTrue(BlockingStore.wants(event("blocking", "Changed", ["list": []])))
        XCTAssertTrue(BlockingStore.wants(event("conn", "State", ["state": "connected"])))
        XCTAssertFalse(BlockingStore.wants(event("omemo", "TrustList")))
    }

    func testARoomTakesItsOwnRoomsEventsOnly() {
        let room = "team@conf.example.org"
        let wants = { (event: XMPPEvent) in RoomViewModel.wants(event, owner: self.owner, room: room) }
        XCTAssertTrue(wants(event("chatlist", "Item", ["item": ["jid": "team@conf.example.org?join", "groupchat": true]])))
        XCTAssertFalse(wants(event("chatlist", "Item", ["item": ["jid": "ann@example.org"]])))
        XCTAssertTrue(wants(event("message", "ChatState", ["jid": "team@conf.example.org?join", "state": "composing", "nick": "bo"])))
        XCTAssertFalse(wants(event("message", "ChatState", ["jid": "other@conf.example.org?join", "state": "composing", "nick": "bo"])))
        XCTAssertTrue(wants(event("conn", "State", ["state": "connected"])))
        XCTAssertFalse(wants(event("presence", "Changed")))
        XCTAssertFalse(RoomViewModel.wants(event("conn", "State", ["acc": "other@example.org", "state": "connected"]), owner: owner, room: room))
    }

    func testTheDevicesScreenTakesItsPeersKeysOnly() {
        let wants = { (event: XMPPEvent) in OMEMODevicesModel.wants(event, owner: self.owner, peer: self.peer) }
        XCTAssertTrue(wants(event("omemo", "TrustList", ["trustList": []])))
        XCTAssertFalse(wants(event("omemo", "TrustList", ["jid": "bob@example.org", "trustList": []])))
        XCTAssertTrue(wants(event("omemo", "BlindTrust", ["value": true])))
        XCTAssertTrue(wants(event("presence", "Changed")), "its devices are named by their clients")
        XCTAssertFalse(wants(event("presence", "Changed", ["jid": "bob@example.org"])))
    }

    func testTheContactCardTakesItsContactsNewsOnly() {
        let wants = { (event: XMPPEvent) in ContactInfoViewModel.wants(event, owner: self.owner, peer: self.peer) }
        XCTAssertTrue(wants(event("presence", "Changed")))
        XCTAssertFalse(wants(event("presence", "Changed", ["jid": "bob@example.org"])))
        XCTAssertTrue(wants(event("presence", "Changed", ["jid": "bob@example.org", "action": "clear"])))
        XCTAssertTrue(wants(event("nick", "Changed")))
        XCTAssertFalse(wants(event("nick", "Changed", ["jid": "bob@example.org"])))
        XCTAssertTrue(wants(event("roster", "Changed", ["jid": "bob@example.org"])))
        XCTAssertFalse(wants(event("omemo", "TrustList", ["jid": "bob@example.org"])))
    }

    // The open chat takes its name from its row: a nick or a card changing
    // somewhere is no reason to wake it, a roster read whole is.
    func testTheOpenChatTakesNoNickOrCardNews() {
        let wants = { (event: XMPPEvent) in ChatViewModel.wants(event, owner: self.owner, chatJID: "ann@example.org") }
        XCTAssertFalse(wants(event("vcard", "Update")))
        XCTAssertFalse(wants(event("nick", "Changed")))
        XCTAssertFalse(wants(event("roster", "Changed", ["action": "set", "jid": "ann@example.org"])))
        XCTAssertTrue(wants(event("roster", "Changed", ["action": "clear", "jid": ""])))
        XCTAssertTrue(wants(event("chatlist", "Item", ["item": ["jid": "ann@example.org", "name": "Ann"]])))
    }

    func testAnAvatarUpdateRedrawsItsOwnPairAlone() async throws {
        let transport = FakeTransport()
        transport.answerRequests { _ in .null }
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        env.avatars.start()
        let bob = try BareJID("bob@example.org")
        let annSlot = env.avatars.slot(for: peer, account: owner)
        let bobSlot = env.avatars.slot(for: bob, account: owner)
        XCTAssertTrue(annSlot === env.avatars.slot(for: peer, account: owner), "one slot per pair, kept")

        var bobChanges = 0
        let subscription = bobSlot.objectWillChange.sink { _ in bobChanges += 1 }
        defer { subscription.cancel() }
        // Let the service's subscription reach the runtime before the event.
        try await Task.sleep(for: .milliseconds(50))
        transport.emit("avatar", "Update", ["acc": "me@example.org", "jid": "ann@example.org", "hash": "0123abcd"])
        await waitUntil { await MainActor.run { annSlot.hasAvatar } }
        XCTAssertTrue(env.avatars.hasAvatar(for: peer, account: owner))
        XCTAssertEqual(bobChanges, 0)
        XCTAssertFalse(bobSlot.hasAvatar)
    }
}
