import Foundation
import XCTest
@testable import AnotherIM

/// Invite a contact (backport WP5, web's `state/invite.ts`): the code
/// `roster invite` mints, the pasted invitation `roster accept_invite`
/// takes, what the field refuses, and a sign-in code handed to the link
/// inbox rather than accepted here.
@MainActor
final class InviteContactTests: XCTestCase {
    private let account = "me@example.org"
    private let invitation = "xmpp:juliet@example.org?roster;preauth=T0k3n"

    private struct Harness {
        let model: InviteCodeModel
        let transport: FakeTransport
        let env: AppEnvironment
    }

    private func makeModel(acceptURI: String? = nil) async throws -> Harness {
        let transport = FakeTransport()
        transport.answerRequests { frame in
            switch "\(frame.module) \(frame.method)" {
            case "roster invite": return "xmpp:me@example.org?roster;preauth=fresh"
            case "roster accept_invite": return "juliet@example.org"
            default: return nil
            }
        }
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        let model = InviteCodeModel(env: env, acceptURI: acceptURI, account: try BareJID(account))
        return Harness(model: model, transport: transport, env: env)
    }

    private func eventually(timeout: Duration = .seconds(5), file: StaticString = #filePath, line: UInt = #line, _ condition: () -> Bool) async {
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        while clock.now < deadline {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(2))
        }
        XCTFail("the condition did not hold within \(timeout)", file: file, line: line)
    }

    func testOpeningMintsACodeAndDrawsIt() async throws {
        let harness = try await makeModel()
        let (model, transport) = (harness.model, harness.transport)
        await model.start()
        await eventually { !model.uri.isEmpty }
        XCTAssertEqual(model.uri, "xmpp:me@example.org?roster;preauth=fresh")
        XCTAssertNotNil(model.qrImage)
        XCTAssertFalse(model.busy)
        XCTAssertEqual(transport.last("roster", "invite")?.args, ["acc": .string(account)], "single-use: no reusable, no ttl")
    }

    func testOpenedWithAnInvitationItStartsOnTheAcceptHalf() async throws {
        let harness = try await makeModel(acceptURI: " \(invitation) ")
        let (model, transport) = (harness.model, harness.transport)
        await model.start()
        await settle()
        XCTAssertEqual(model.pasted, invitation)
        XCTAssertNil(transport.last("roster", "invite"), "no code of its own until New code")
        XCTAssertEqual(model.uri, "")
    }

    func testAPastedInvitationIsAcceptedAndNamesWhoItWentTo() async throws {
        let harness = try await makeModel(acceptURI: invitation)
        let (model, transport) = (harness.model, harness.transport)
        await model.start()
        model.accept()
        await eventually { !model.accepted.isEmpty }
        XCTAssertEqual(model.accepted, "juliet@example.org")
        XCTAssertEqual(model.pasted, "", "the field is emptied once it went")
        XCTAssertEqual(transport.last("roster", "accept_invite")?.args, ["acc": .string(account), "uri": .string(invitation)])
    }

    func testAcceptTappedBeforeTheAccountsAreReadIsDoneOnceTheyAre() async throws {
        let account = account
        let transport = FakeTransport()
        transport.answerRequests { frame in
            switch "\(frame.module) \(frame.method)" {
            case "account list": return [.string(account)]
            case "account get": return ["jid": .string(account), "enabled": true]
            case "roster accept_invite": return "juliet@example.org"
            default: return nil
            }
        }
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        let model = InviteCodeModel(env: env, acceptURI: invitation)
        model.accept()
        XCTAssertEqual(model.error, "", "no account yet is not no account")
        XCTAssertNil(transport.last("roster", "accept_invite"))
        await model.start()
        await eventually { !model.accepted.isEmpty }
        XCTAssertEqual(transport.last("roster", "accept_invite")?.args, ["acc": .string(account), "uri": .string(invitation)])
    }

    func testWhatIsNeitherAnInvitationNorASignInCodeIsRefusedHere() async throws {
        let harness = try await makeModel(acceptURI: "xmpp:juliet@example.org?message")
        let (model, transport) = (harness.model, harness.transport)
        await model.start()
        model.accept()
        XCTAssertEqual(model.error, "That is not a sign-in code or an invitation link.")
        model.pasted = "hello"
        XCTAssertEqual(model.error, "", "typing clears the line")
        model.accept()
        XCTAssertEqual(model.error, "That is not a sign-in code or an invitation link.")
        await settle()
        XCTAssertNil(transport.last("roster", "accept_invite"))
    }

    func testASignInCodeGoesToTheLinkInbox() async throws {
        let code = "xmpp:me@example.org?login;token=abc;mech=HT-SHA-256-NONE"
        let harness = try await makeModel(acceptURI: code)
        let (model, transport, env) = (harness.model, harness.transport, harness.env)
        await model.start()
        model.accept()
        XCTAssertTrue(model.handedOff, "the sheet closes")
        await eventually { env.links.pending != nil }
        XCTAssertEqual(env.links.pending?.uri, code)
        XCTAssertNil(transport.last("roster", "accept_invite"))
    }

    func testARefusalIsSaidInTheBackendsWords() async throws {
        let harness = try await makeModel(acceptURI: invitation)
        let (model, transport) = (harness.model, harness.transport)
        transport.onSend = { [weak transport] frame in
            guard let transport, let token = frame.token, frame.method == "accept_invite" else { return }
            transport.fail(token, "the invitation names no account")
        }
        await model.start()
        model.accept()
        await eventually { !model.error.isEmpty }
        XCTAssertTrue(model.error.contains("the invitation names no account"), model.error)
        XCTAssertEqual(model.accepted, "")
        XCTAssertFalse(model.busy)
    }
}
