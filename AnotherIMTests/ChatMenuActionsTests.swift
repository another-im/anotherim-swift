import Foundation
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
}
