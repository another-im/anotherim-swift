import Foundation
import UIKit
import XCTest
@testable import AnotherIM

/// What the chat's menus ask of libtacky beside the rows: Clear history… and View XML.
@MainActor
final class ChatMenuActionsTests: XCTestCase {
    private let owner = try! BareJID("me@example.org") // swiftlint:disable:this force_try

    private func model(jid: String = "ann@example.org") async throws -> (ChatViewModel, FakeTransport) {
        let transport = FakeTransport()
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        transport.answerRequests { frame in
            switch (frame.module, frame.method) {
            case ("message", "raw_xml"): return "<message><body>hi</body></message>"
            case ("message", "clear_history"): return 3
            default: return .null
            }
        }
        let entry = ChatEntry(["jid": .string(jid), "kind": "chat"])
        return (ChatViewModel(appEnv: env, owner: owner, peer: try BareJID(jid), entry: entry), transport)
    }

    func testClearHistoryClearsTheChatAndIsNotOfferedInASecretOne() async throws {
        let (model, transport) = try await model()
        XCTAssertTrue(model.canClearHistory)
        await model.clearHistory()
        XCTAssertEqual(transport.last("message", "clear_history")?.args, ["acc": "me@example.org", "chat": "ann@example.org"])
        let (secret, _) = try await self.model(jid: "42+e2e-7@telegram.example.org")
        XCTAssertFalse(secret.canClearHistory)
    }

    func testViewXMLReadsTheStoredStanzaByTheRowsID() async throws {
        let (model, transport) = try await model()
        let message = TackyMessage(["id": "r1", "timestamp": 5, "jid": "ann@example.org", "content": ["type": "text", "body": "hi"]])
        let xml = try await model.rawXML(of: message)
        XCTAssertEqual(transport.last("message", "raw_xml")?.args, ["acc": "me@example.org", "chat": "ann@example.org", "id": "r1"])
        XCTAssertEqual(MessageXML.formatted(xml), "<message>\n  <body>hi</body>\n</message>")
    }

    func testALinkInTheWordsOpensWhomOrWhatItNames() async throws {
        let (model, _) = try await model()
        let bob = TackyTypes.Mention(begin: 0, end: 3, jid: "bob@example.org", uri: "xmpp:bob@example.org")
        XCTAssertEqual(model.linkTarget(try XCTUnwrap(BodyLinks.mentionURL(bob))), .contact(try BareJID("bob@example.org")))
        let me = TackyTypes.Mention(begin: 0, end: 2, jid: "me@example.org", uri: "xmpp:me@example.org")
        XCTAssertEqual(model.linkTarget(try XCTUnwrap(BodyLinks.mentionURL(me))), .nothing)
        XCTAssertEqual(model.linkTarget(try XCTUnwrap(URL(string: "xmpp:room@conf.example.org?join"))), .xmpp("xmpp:room@conf.example.org?join"))
        XCTAssertEqual(model.linkTarget(try XCTUnwrap(URL(string: "https://example.org"))), .system)
        XCTAssertEqual(model.nickMentions(in: "@ann hi"), [], "no room, no nicks")
    }

    /// Copy stays on this device, for a while (audit S8)
    func testCopyIsLocalOnly() async throws {
        let (model, _) = try await model()
        model.copyBody(TackyMessage(["id": "r1", "timestamp": 5, "content": ["type": "text", "body": "secret words"]]))
        XCTAssertEqual(UIPasteboard.general.string, "secret words")
        XCTAssertEqual(UIPasteboard.general.items.count, 1)
    }
}

extension ChatMenuActionsTests {
    /// the yes to "Call without encryption?" hands back the invite it was asked for, so a voice channel's call opens
    /// its own screen, and only once
    func testTheYesToACallWithoutEncryptionHandsBackItsInvite() async throws {
        let (model, _) = try await model(jid: "voice.team@muc2.example")
        XCTAssertNil(model.joinCallWithoutEncryption())
        let invite = TackyMessage(["timestamp": 1, "id": "m1", "content": [
            "type": "call_invite", "room": "voice.team@muc2.example", "inviter": "ann@example.org", "state": "pending", "voice": true
        ]])
        model.clearJoinAsk = ChatViewModel.ClearJoinAsk(message: invite, video: false)
        let joined = try XCTUnwrap(model.joinCallWithoutEncryption())
        XCTAssertEqual(joined.callInvite?.voice, true)
        XCTAssertEqual(joined.callInvite?.room, "voice.team@muc2.example")
        XCTAssertNil(model.clearJoinAsk)
        XCTAssertNil(model.joinCallWithoutEncryption())
    }
}
