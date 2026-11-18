import XCTest
@testable import AnotherIM

@MainActor
final class GatewayNetworkTests: XCTestCase {
    private let account = "me@example.org"

    func testAGatewaysTypeIsTheNetworkOfWhoIsBehindIt() async throws {
        let (backend, transport) = try await makeBackend()
        let api = TackyAPI(backend: backend)
        transport.answerRequests { frame in
            switch "\(frame.module) \(frame.method)" {
            case "search services":
                return [["jid": "telegram.example.org", "identities": [["category": "gateway", "type": "telegram"]]]]

            case "disco info":
                return frame.args["jid"].stringValue == "bridge.example.net"
                    ? ["identities": [["category": "gateway", "type": "xyzzy"]]]
                    : ["identities": [["category": "server", "type": "im"]]]

            default:
                return .null
            }
        }
        let domains = GatewayDomains()
        XCTAssertNil(domains.knownNetwork(of: "123@telegram.example.org", acc: account), "nothing asked yet")
        let contact = await domains.network(of: "123@telegram.example.org", acc: account, api: api)
        XCTAssertEqual(contact, .telegram)
        XCTAssertEqual(domains.knownNetwork(of: "-100200@telegram.example.org", acc: account), .telegram, "a room on it too")
        let itself = await domains.network(of: "telegram.example.org", acc: account, api: api)
        XCTAssertNil(itself, "the gateway's own chat wears none")
        let other = await domains.network(of: "bob@bridge.example.net", acc: account, api: api)
        XCTAssertEqual(other, .bridge, "a type with no mark is a bridge")
        let plain = await domains.network(of: "carol@example.net", acc: account, api: api)
        XCTAssertNil(plain)
    }

    func testTheBridgesSpellingsAreOneNetwork() {
        XCTAssertEqual(ChatNetwork(gatewayType: " Telegram "), .telegram)
        XCTAssertEqual(ChatNetwork(gatewayType: "sms"), .phone)
        XCTAssertEqual(ChatNetwork(gatewayType: "smtp"), .email)
        XCTAssertEqual(ChatNetwork(gatewayType: "messenger"), .facebook)
    }
}
