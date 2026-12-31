import Foundation
import XCTest
@testable import AnotherIM

/// An invitation to a group answered: which chat opens, what a refusal says, and when the chat goes.
@MainActor
final class RoomInvitationTests: XCTestCase {
    private let owner = try! BareJID("me@example.org") // swiftlint:disable:this force_try
    private let room = "team@conf.example.org"

    private func makeEnv(refusing refusal: String? = nil) async throws -> (AppEnvironment, FakeTransport) {
        let transport = FakeTransport()
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        transport.onSend = { [weak transport] frame in
            guard let transport, let token = frame.token else { return }
            if let refusal, frame.method == "accept_invite" { return transport.fail(token, refusal) }
            transport.answer(token, .null)
        }
        return (env, transport)
    }

    private func invitation(to room: String) -> TackyMessage {
        TackyMessage(["timestamp": 1, "id": "r1", "content": ["type": "invite", "body": "", "room": .string(room), "state": "pending"]])
    }

    private func row(invited: Bool) -> ChatEntry {
        ChatEntry(["jid": .string("\(room)?join"), "kind": "muc", "name": "Team", "invited": .bool(invited)])
    }

    private func eventually(file: StaticString = #filePath, line: UInt = #line, _ condition: () -> Bool) async {
        for _ in 0 ..< 1000 {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(5))
        }
        XCTFail("the condition did not hold", file: file, line: line)
    }

    func testAnAcceptedCardNamesTheGroupToOpenButNotFromItsOwnChat() async throws {
        let (env, transport) = try await makeEnv()
        let inviter = ChatViewModel(appEnv: env, owner: owner, peer: try BareJID("ann@example.org"))
        let opened = await inviter.acceptInvite(invitation(to: room))
        XCTAssertEqual(opened, try BareJID(room))
        XCTAssertEqual(transport.last("muc", "accept_invite")?.args["chat"], "ann@example.org")

        let own = ChatViewModel(appEnv: env, owner: owner, peer: try BareJID(room), entry: row(invited: true))
        let same = await own.acceptInvite(invitation(to: room))
        XCTAssertNil(same)
        XCTAssertNil(own.lastError)
    }

    func testAFailedAcceptIsSaidAndOpensNothing() async throws {
        let (env, _) = try await makeEnv(refusing: "No connection")
        let chat = ChatViewModel(appEnv: env, owner: owner, peer: try BareJID("ann@example.org"))
        let opened = await chat.acceptInvite(invitation(to: room))
        XCTAssertNil(opened)
        XCTAssertEqual(chat.lastError, "No connection")
    }

    func testARoomsRefusalOfAnAcceptedInvitationIsSaidInItsChatOnce() async throws {
        let (env, _) = try await makeEnv()
        let channel = "team.general@mux.example.org"
        let refused = Muc2Event.joinRefused(room: "team@mux.example.org", condition: "not-authorized", app: "", text: "By invitation only")
        let chat = ChatViewModel(appEnv: env, owner: owner, peer: try BareJID(channel), isRoom: true)
        let other = ChatViewModel(appEnv: env, owner: owner, peer: try BareJID(room), isRoom: true)
        env.muc2.apply(refused, owner: owner)
        XCTAssertNil(chat.lastError, "a join asked for elsewhere says it there")

        try await env.muc2.acceptInvite(owner, chat: "\(channel)?join", id: "r1", room: channel)
        env.muc2.apply(refused, owner: owner)
        XCTAssertEqual(chat.lastError, "By invitation only")
        XCTAssertNil(other.lastError)

        chat.clearLastError()
        env.muc2.apply(refused, owner: owner)
        XCTAssertNil(chat.lastError)
    }

    func testAChannelsInvitationIsJoinedThroughItsRoom() {
        XCTAssertTrue(Muc2Rules.isJoined(through: "team@mux.example.org", invited: "team@mux.example.org"))
        XCTAssertTrue(Muc2Rules.isJoined(through: "team@mux.example.org", invited: "team.general@mux.example.org"))
        XCTAssertFalse(Muc2Rules.isJoined(through: "team@mux.example.org", invited: "tea.general@mux.example.org"))
        XCTAssertFalse(Muc2Rules.isJoined(through: "team@mux.example.org", invited: "team.general@other.example.org"))
        XCTAssertFalse(Muc2Rules.isJoined(through: "team@mux.example.org", invited: "teams@mux.example.org"))
    }

    func testADeclinedInvitationClosesItsChatAndAGroupThatWentDoesNot() async throws {
        for invited in [true, false] {
            let (env, transport) = try await makeEnv()
            let chat = ChatViewModel(appEnv: env, owner: owner, peer: try BareJID(room), entry: row(invited: invited))
            let hold = ChatScreenHold(chat: chat)
            hold.appeared()
            defer { hold.disappeared() }
            try await Task.sleep(for: .milliseconds(200))
            transport.emit("chatlist", "Remove", ["acc": "me@example.org", "jid": .string("\(room)?join")])
            await eventually { chat.entry == nil }
            XCTAssertEqual(chat.isGone, invited)
        }
    }

    func testADeclinedInvitationClosesAChatThatHasHistory() async throws {
        for joined in [false, true] {
            let (env, transport) = try await makeEnv()
            let chat = ChatViewModel(appEnv: env, owner: owner, peer: try BareJID(room), entry: row(invited: true))
            let hold = ChatScreenHold(chat: chat)
            hold.appeared()
            defer { hold.disappeared() }
            try await Task.sleep(for: .milliseconds(200))
            for state in joined ? ["autojoin", "closed"] : ["neither", "closed"] {
                let item: JSONValue = ["jid": .string("\(room)?join"), "kind": "muc", state: true]
                transport.emit("chatlist", "Item", ["acc": "me@example.org", "jid": .string("\(room)?join"), "item": item])
            }
            await eventually { chat.entry?.closed == true }
            XCTAssertEqual(chat.isGone, !joined)
        }
    }

    private func invite(_ id: String, to room: String, _ state: String = "pending") -> JSONValue {
        ["timestamp": 1, "id": .string(id), "content": ["type": "invite", "body": "", "room": .string(room), "state": .string(state)]]
    }

    /// a store holding these messages in these chats
    private func makeEnv(holding chats: [String: [JSONValue]]) async throws -> (AppEnvironment, FakeTransport) {
        let (env, transport) = try await makeEnv()
        transport.onSend = { [weak transport] frame in
            guard let transport, let token = frame.token else { return }
            guard frame.method == "goto" else { return transport.answer(token, .null) }
            transport.answer(token, ["messages": .array(chats[frame.args["chat"].stringValue] ?? []), "anchor": 1])
        }
        return (env, transport)
    }

    private func declined(_ transport: FakeTransport) -> [String] {
        transport.calls("muc", "decline_invite").map { "\($0.args["chat"].stringValue) \($0.args["id"].stringValue)" }
    }

    func testDeclineInTheListAnswersEveryInvitationStillWaiting() async throws {
        let (env, transport) = try await makeEnv(holding: [
            "\(room)?join": [invite("r0", to: room, "declined"), invite("r1", to: room), invite("r2", to: room)]
        ])
        let entry = ChatEntry(["jid": .string("\(room)?join"), "kind": "muc", "invited": true, "last_message": invite("r2", to: room)])
        try await ChatsListViewModel(appEnv: env).declineRoomInvite(ChatListItem(owner: owner, entry: entry))
        XCTAssertEqual(declined(transport), ["\(room)?join r1", "\(room)?join r2"])
        await eventually { transport.last("chatlist", "close")?.args["jid"].stringValue == "\(room)?join" }
        XCTAssertEqual(transport.last("message", "goto")?.args["source"], "local", "the room would not answer us")
    }

    func testDeclineOnACardAnswersTheGroupsOwnChatTooAndLeavesOtherGroups() async throws {
        let other = "soup@conf.example.org"
        let (env, transport) = try await makeEnv(holding: [
            "ann@example.org": [invite("r1", to: room), invite("o1", to: other), invite("r3", to: room)],
            "\(room)?join": [invite("r2", to: room)]
        ])
        ChatViewModel(appEnv: env, owner: owner, peer: try BareJID("ann@example.org")).declineInvite(invitation(to: room))
        await eventually { declined(transport).count >= 3 }
        XCTAssertEqual(Set(declined(transport)), ["ann@example.org r1", "ann@example.org r3", "\(room)?join r2"])
    }

    func testARowWithNoInvitationLeftIsClosed() async throws {
        let (env, transport) = try await makeEnv(holding: [:])
        try await ChatsListViewModel(appEnv: env).declineRoomInvite(ChatListItem(owner: owner, entry: row(invited: true)))
        XCTAssertEqual(declined(transport), [])
        await eventually { transport.calls("chatlist", "close").count == 1 }
    }
}
