@testable import AnotherIM
import XCTest

@MainActor
final class ChatContactRequestTests: XCTestCase {
    private func subscribe(_ transport: FakeTransport, nick: String = "Mom", status: String = "hi, it's me") {
        transport.emit("roster", "Subscribe", [
            "acc": "me@example.org", "jid": "lena@example.org", "type": "subscribe",
            "nick": .string(nick), "status": .string(status), "preauth": false
        ])
    }

    func testTheRequestShowsWithTheAddressAndAcceptIsApproveAlone() async throws {
        let (runtime, transport) = try await makeRuntime()
        let request = ChatContactRequest(owner: try BareJID("me@example.org"), peer: try BareJID("lena@example.org"))
        await request.start(runtime: runtime)
        XCTAssertNil(request.asking)
        subscribe(transport)
        await waitUntil { await MainActor.run { request.asking != nil } }
        XCTAssertEqual(request.asking?.line, "hi, it's me")
        XCTAssertEqual(request.who(chatName: "lena@example.org"), "Mom · lena@example.org")
        transport.clear()
        await request.accept()
        XCTAssertEqual(transport.sent.map { "\($0.module) \($0.method)" }, ["roster approve"])
        XCTAssertNil(request.asking)
        let left = await runtime.subscriptionRequests(for: try BareJID("me@example.org"))
        XCTAssertTrue(left.isEmpty)
        request.stop()
    }

    func testWhoAsksIsLeftOutOnlyWhenTheHeaderSaysTheSameNameAndAddress() async throws {
        let (runtime, transport) = try await makeRuntime()
        let request = ChatContactRequest(owner: try BareJID("me@example.org"), peer: try BareJID("lena@example.org"))
        await request.start(runtime: runtime)
        subscribe(transport)
        await waitUntil { await MainActor.run { request.asking != nil } }
        XCTAssertNil(request.who(chatName: "Mom", headerAddress: "lena@example.org"))
        XCTAssertEqual(request.who(chatName: "Mom", headerAddress: nil), "Mom · lena@example.org")
        XCTAssertEqual(request.who(chatName: "Lena", headerAddress: "lena@example.org"), "Mom · lena@example.org")
        request.stop()
    }

    func testDeclineIsDenyAndAnotherPersonsRequestIsNotThisChats() async throws {
        let (runtime, transport) = try await makeRuntime()
        let request = ChatContactRequest(owner: try BareJID("me@example.org"), peer: try BareJID("bob@example.org"))
        await request.start(runtime: runtime)
        subscribe(transport)
        let me = try BareJID("me@example.org")
        await waitUntil { await !runtime.subscriptionRequests(for: me).isEmpty }
        await settle()
        XCTAssertNil(request.asking)

        let lena = ChatContactRequest(owner: try BareJID("me@example.org"), peer: try BareJID("lena@example.org"))
        await lena.start(runtime: runtime)
        XCTAssertEqual(lena.asking?.nick, "Mom")
        XCTAssertEqual(lena.who(chatName: "x"), "Mom · lena@example.org")
        transport.clear()
        await lena.decline()
        XCTAssertNotNil(transport.last("roster", "deny"))
        XCTAssertNil(lena.asking)
        request.stop()
        lena.stop()
    }

    /// a gateway the account's server lists reads as that gateway, and Accept names it (item 14)
    func testAGatewaysRequestReadsAsTheGateway() async throws {
        let (runtime, transport) = try await makeRuntime()
        let owner = try BareJID("me@example.org")
        let gateway = TackyService(.object([
            "jid": "telegram.example.org", "name": "", "category": "gateway", "type": "telegram",
            "features": ["jabber:iq:gateway"], "identities": [["category": "gateway", "type": "telegram", "name": "Telegram"]]
        ]))
        GatewayList.shared.apply(owner, services: [gateway], api: await runtime.api)
        let request = ChatContactRequest(owner: owner, peer: try BareJID("telegram.example.org"))
        await request.start(runtime: runtime)
        transport.emit("roster", "Subscribe", ["acc": "me@example.org", "jid": "telegram.example.org", "type": "subscribe", "nick": "", "status": "", "preauth": false])
        await waitUntil { await MainActor.run { request.gateway != nil } }
        XCTAssertEqual(request.who(chatName: "telegram.example.org"), "The Telegram gateway you linked")
        XCTAssertEqual(request.lineText, ChatContactRequest.gatewayLine)
        transport.clear()
        await request.accept()
        XCTAssertEqual(transport.sent.map { "\($0.module) \($0.method)" }, ["roster item", "roster approve"])
        request.stop()
    }
}
