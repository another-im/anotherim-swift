import XCTest
@testable import AnotherIM

final class GatewayTests: XCTestCase {
    private let account = try! BareJID("me@example.org") // swiftlint:disable:this force_try

    private func service(
        _ jid: String, category: String = "", type: String = "", features: [String] = [], identities: [JSONValue] = []
    ) -> TackyService {
        TackyService(.object([
            "jid": .string(jid),
            "name": "",
            "category": .string(category),
            "type": .string(type),
            "features": .array(features.map(JSONValue.string)),
            "identities": .array(identities)
        ]))
    }

    func testAGatewayIsKnownByItsIdentity() throws {
        let gateway = try XCTUnwrap(GatewayEntry(account: account, service: service(
            "Telegram.Example.org",
            features: ["jabber:iq:register", "jabber:iq:gateway"],
            identities: [["category": "gateway", "type": "telegram", "name": "Telegram bridge"]]
        )))
        XCTAssertEqual(gateway.jid, "telegram.example.org")
        XCTAssertEqual(gateway.network, .telegram)
        XCTAssertEqual(gateway.title, "Telegram bridge")
        XCTAssertTrue(gateway.registers)
        XCTAssertTrue(gateway.translates)
        XCTAssertFalse(gateway.commands)
        XCTAssertNil(gateway.registered)
    }

    func testAServiceThatIsNoGatewayIsLeftOut() {
        XCTAssertNil(GatewayEntry(account: account, service: service("upload.example.org", identities: [["category": "store", "type": "file", "name": ""]])))
    }

    func testAGatewayWithNoNameIsCalledByItsNetwork() throws {
        let gateway = try XCTUnwrap(GatewayEntry(account: account, service: service("matrix.example.org", category: "gateway", type: "matrix")))
        XCTAssertEqual(gateway.title, "Matrix")
        XCTAssertFalse(gateway.registers)
    }

    func testAMatrixIdIsWrittenAsTheGatewayWritesItsUsers() throws {
        let gateway = try XCTUnwrap(GatewayEntry(account: account, service: service("matrix.example.org", category: "gateway", type: "matrix")))
        XCTAssertEqual(GatewayCandidate.matrix("@alice:matrix.org", gateway: gateway)?.jid.rawValue, "alice%matrix.org@matrix.example.org")
        XCTAssertNil(GatewayCandidate.matrix("alice", gateway: gateway))
        XCTAssertNil(GatewayCandidate.matrix("@alice", gateway: gateway))
    }

    func testAFilledFormGoesBackOneValueOrAList() {
        let form = DataForm(.object(["fields": [
            ["var": "FORM_TYPE", "type": "hidden", "value": ["jabber:iq:register"]],
            ["var": "intro", "type": "fixed", "value": ["Hello"]],
            ["var": "phone", "type": "text-single", "required": true, "value": []],
            ["var": "methods", "type": "list-multi", "value": ["qr"]]
        ]]))
        XCTAssertFalse(form.isComplete([:]))
        let values = ["phone": ["+3725555555"]]
        XCTAssertTrue(form.isComplete(values))
        let wire = form.wireValues(values)
        XCTAssertEqual(wire["phone"], .string("+3725555555"))
        XCTAssertEqual(wire["methods"], .array([.string("qr")]))
        XCTAssertNil(wire["FORM_TYPE"])
        XCTAssertNil(wire["intro"])
    }

    func testARegistrationSaysItsFormAndPictures() {
        let picture = Data([0x89, 0x50, 0x4E, 0x47])
        let answer = GatewayRegistration(.object([
            "registered": false,
            "form": ["fields": [["var": "qr", "type": "fixed", "value": [], "media": ["cid": "sha1+x@bob.xmpp.org", "type": "image/png"]]]],
            "media": ["qr": ["data": .string(picture.base64EncodedString()), "type": "image/png"]],
            "instructions": "Scan the code"
        ]))
        XCTAssertFalse(answer.registered)
        XCTAssertEqual(answer.form?.fields.first?.mediaCID, "sha1+x@bob.xmpp.org")
        XCTAssertEqual(answer.media["qr"], picture)
        XCTAssertEqual(answer.instructions, "Scan the code")
    }
}
