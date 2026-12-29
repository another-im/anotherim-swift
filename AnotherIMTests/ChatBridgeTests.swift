import XCTest
@testable import AnotherIM

/// A chat through a gateway: no OMEMO is offered or left on there, and nothing is said before the gateway is known.
@MainActor
final class ChatBridgeTests: XCTestCase {
    private func makeChat(_ peer: String, enabled: Bool = true, isRoom: Bool = false, isHeld: Bool = false, isEligible: Bool = false) async throws -> (ChatViewModel, FakeTransport) {
        let transport = FakeTransport()
        transport.answerRequests { frame in
            switch "\(frame.module) \(frame.method)" {
            case "search services":
                return [
                    ["jid": "telegram.bridges.example", "identities": [["category": "gateway", "type": "telegram"]]],
                    ["jid": "matrix.bridges.example", "identities": [["category": "gateway", "type": "matrix"]]]
                ]

            case "disco info": return ["identities": [["category": "server", "type": "im"]]]

            case "omemo is_enabled": return .bool(enabled)

            case "omemo room_status":
                return [
                    "jid": .string(peer), "eligible": .bool(isEligible), "enabled": .bool(isHeld), "members": [], "member_list": "none",
                    "profile": "", "reasons": ["not_members_only", "gateway"], "unreachable": []
                ]

            case "omemo trust_list", "roster get", "chatlist get", "blocking list": return .array([])

            default: return .null
            }
        }
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        transport.emit("conn", "State", ["acc": "me@bridges.example", "state": "connected"])
        let owner = try BareJID("me@bridges.example")
        await waitUntil { (try? await env.xmppRuntime().state(for: owner).permitsOnlineActions) == true }
        let chat = ChatViewModel(appEnv: env, owner: owner, peer: try BareJID(peer), isRoom: isRoom)
        XCTAssertFalse(chat.securityState?.isShown == true, "nothing before the gateway is known")
        XCTAssertNil(chat.encryptionSwitch)
        await chat.start()
        await waitUntil { await MainActor.run { chat.isBridged != nil && (isRoom || chat.omemoEnabled != nil && chat.omemoDevices != nil) } }
        return (chat, transport)
    }

    func testAChatThroughABridgeOffersNoOMEMOAndHasItOff() async throws {
        let (chat, transport) = try await makeChat("7@telegram.bridges.example")
        XCTAssertEqual(chat.securityState, .bridged)
        XCTAssertNil(chat.encryptionSwitch)
        await waitUntil { transport.last("omemo", "set_enabled") != nil }
        XCTAssertEqual(transport.last("omemo", "set_enabled")?.args["value"].boolValue, false)
        XCTAssertNil(transport.last("omemo", "prepare_chat"))

        chat.toggleEncryption()
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(transport.calls("omemo", "set_enabled").count, 1, "no way to switch it on")
        chat.stop()
    }

    func testAnXMPPContactAndAMatrixOneKeepTheSwitch() async throws {
        for peer in ["ann@people.example", "ann@matrix.bridges.example"] {
            let (chat, transport) = try await makeChat(peer)
            XCTAssertEqual(chat.securityState, .noDevices, peer)
            XCTAssertEqual(chat.encryptionSwitch, true, peer)
            await waitUntil { transport.last("omemo", "prepare_chat") != nil }
            XCTAssertNotNil(transport.last("omemo", "prepare_chat"), peer)
            XCTAssertNil(transport.last("omemo", "set_enabled"), peer)
            chat.stop()
        }
    }

    func testARoomThroughABridgeSaysSoAndOtherRoomsSayNothing() async throws {
        for (room, state) in [("7@telegram.bridges.example", ChatSecurityState.bridged), ("7@matrix.bridges.example", nil), ("7@conference.example", nil)] {
            let (chat, transport) = try await makeChat(room, isRoom: true)
            XCTAssertEqual(chat.isBridged, state != nil, room)
            XCTAssertEqual(chat.securityState, state, room)
            XCTAssertNil(chat.encryptionSwitch, room)
            XCTAssertNil(transport.last("omemo", "set_enabled"), room)
            XCTAssertNil(transport.last("omemo", "prepare_chat"), room)
            chat.stop()
        }
    }

    func testWhatAnOpenRoomRefusedOffersNoRetryUntilItCanBeEncryptedAgain() async throws {
        func failed(_ error: String) -> TackyMessage {
            TackyMessage([
                "id": "a", "timestamp": 1, "is_outgoing": true, "encryption": "omemo", "server_status": "failed", "fail_reason": "encrypt",
                "error": .string(error)
            ])
        }
        let refused = [
            failed("7@conference.example can no longer be encrypted (not_members_only)"), failed("7@conference.example cannot use OMEMO (not_members_only)"),
            failed("an encrypted file is not sent without encryption")
        ]
        for (isHeld, isEligible) in [(true, false), (false, false), (true, true), (false, true)] {
            let (chat, _) = try await makeChat("7@conference.example", isRoom: true, isHeld: isHeld, isEligible: isEligible)
            await waitUntil { await MainActor.run { chat.room?.state.omemo != nil } }
            for message in refused {
                XCTAssertEqual(chat.canRetry(message), isEligible, message.error)
                XCTAssertTrue(chat.allowsPlaintextFallback(message), message.error)
            }
            XCTAssertTrue(chat.canRetry(failed("no usable recipients")), "any other failure keeps Retry")
            chat.stop()
        }
    }

    func testARoomThatCanNoLongerBeEncryptedKeepsItsPadlockAndSwitchesOff() async throws {
        for room in ["7@telegram.bridges.example", "7@conference.example"] {
            let (chat, transport) = try await makeChat(room, isRoom: true, isHeld: true)
            await waitUntil { await MainActor.run { chat.encryptionSwitch != nil } }
            XCTAssertEqual(chat.encryptionSwitch, true, room)
            XCTAssertNil(chat.securityState, room)
            chat.toggleEncryption()
            await waitUntil { transport.last("omemo", "set_enabled") != nil }
            XCTAssertEqual(transport.last("omemo", "set_enabled")?.args["value"].boolValue, false, room)
            chat.stop()
        }
    }

    func testALobbyEncryptedInAnUnknownWayHasNoPadlock() async throws {
        let room = "7@conference.example"
        let (chat, transport) = try await makeChat(room, isRoom: true, isHeld: true, isEligible: true)
        await waitUntil { await MainActor.run { chat.encryptionSwitch != nil } }
        transport.emit("chatlist", "Item", ["acc": "me@bridges.example", "jid": .string("\(room)?join"), "item": [
            "jid": .string("\(room)?join"), "kind": "muc", "groupchat": true, "mux_room": .string(room), "mux_encryption": "unsupported"
        ]])
        await waitUntil { await MainActor.run { chat.encryptionSwitch == nil } }
        XCTAssertNil(chat.encryptionSwitch)
        chat.stop()
    }

    func testTheReasonNamesTheGateway() {
        XCTAssertEqual(
            OMEMOChatWords.bridge(.telegram, at: "telegram.bridges.example"),
            "The Telegram gateway at telegram.bridges.example reads your messages to pass them on"
        )
        XCTAssertEqual(OMEMOChatWords.bridge(.bridge, at: "b.example"), "The gateway at b.example reads your messages to pass them on")
    }
}
