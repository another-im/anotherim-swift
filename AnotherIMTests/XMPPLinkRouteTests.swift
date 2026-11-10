import Foundation
import XCTest
@testable import AnotherIM

/// The `xmpp:` links handed to the app (backport WP5): what each XEP-0147
/// query type `account parse_uri` reads becomes (web's
/// `state/deep-link.ts` `classify`), the plain address libtacky refuses,
/// and the inbox that holds a link until a screen can act on it.
@MainActor
final class XMPPLinkRouteTests: XCTestCase {
    private func link(
        _ action: String,
        jid: String = "juliet@example.org",
        domain: String = "example.org",
        username: String = "juliet",
        name: String = "",
        preauth: String = "",
        params: [String: String] = [:]
    ) -> TackyTypes.XmppLink {
        TackyTypes.XmppLink(
            action: action,
            domain: domain,
            ibr: false,
            jid: jid,
            name: name,
            params: params,
            preauth: preauth,
            username: username
        )
    }

    // MARK: - By query type

    func testARosterLinkWithATokenIsAnInvitationAndWithoutOneAContactToAdd() {
        let uri = "xmpp:juliet@example.org?roster;preauth=abc"
        XCTAssertEqual(XMPPLinkRoute.make(link("roster", preauth: "abc"), uri: uri), .invitation(uri: uri))
        XCTAssertEqual(
            XMPPLinkRoute.make(link("roster", name: "Juliet"), uri: "xmpp:juliet@example.org?roster;name=Juliet"),
            .contact(jid: "juliet@example.org", name: "Juliet")
        )
        XCTAssertEqual(
            XMPPLinkRoute.make(link("subscribe"), uri: "xmpp:juliet@example.org?subscribe"),
            .contact(jid: "juliet@example.org", name: nil)
        )
    }

    func testJoinCarriesThePasswordOnlyWhenTheLinkHasOne() {
        let uri = "xmpp:room@conference.example.org?join;password=pw"
        XCTAssertEqual(
            XMPPLinkRoute.make(link("join", jid: "room@conference.example.org", params: ["password": "pw"]), uri: uri),
            .join(room: "room@conference.example.org", password: "pw", uri: uri)
        )
        XCTAssertEqual(
            XMPPLinkRoute.make(link("join", jid: "room@conference.example.org"), uri: "xmpp:room@conference.example.org?join"),
            .join(room: "room@conference.example.org", password: nil, uri: "xmpp:room@conference.example.org?join")
        )
    }

    func testMessageOpensTheChatOfTheBareAddressWithTheBody() {
        let route = XMPPLinkRoute.make(
            link("message", jid: "juliet@example.org/balcony", params: ["body": "Wherefore art thou"]),
            uri: "xmpp:juliet@example.org/balcony?message;body=Wherefore%20art%20thou"
        )
        XCTAssertEqual(route, .chat(jid: "juliet@example.org", body: "Wherefore art thou"))
        XCTAssertEqual(
            XMPPLinkRoute.make(link("message", params: ["body": "  "]), uri: "xmpp:juliet@example.org?message"),
            .chat(jid: "juliet@example.org", body: nil),
            "a blank body puts nothing in the field"
        )
    }

    func testLoginAndRegisterAreTheWelcomesAndTheRestWaitForAnAccount() {
        let login = XMPPLinkRoute.make(link("login"), uri: "xmpp:juliet@example.org?login;token=t")
        XCTAssertEqual(login, .login(uri: "xmpp:juliet@example.org?login;token=t", jid: "juliet@example.org"))
        XCTAssertTrue(login.actsWithoutAccount)

        let register = XMPPLinkRoute.make(
            link("register", jid: "", domain: "example.org", username: "", preauth: "tok"),
            uri: "xmpp:example.org?register;preauth=tok"
        )
        XCTAssertEqual(register, .register(domain: "example.org", username: "", uri: "xmpp:example.org?register;preauth=tok", invitation: true))
        XCTAssertTrue(register.actsWithoutAccount)

        XCTAssertFalse(XMPPLinkRoute.invitation(uri: "x").actsWithoutAccount)
        XCTAssertFalse(XMPPLinkRoute.chat(jid: "a@b", body: nil).actsWithoutAccount)
        XCTAssertEqual(XMPPLinkRoute.make(link("vcard"), uri: "xmpp:juliet@example.org?vcard"), .unsupported(action: "vcard"))
    }

    // MARK: - Without a query

    func testAPlainAddressIsAChatAndAnAuthorityIsSkipped() {
        XCTAssertEqual(XMPPLinkRoute.withoutQuery("xmpp:Juliet@Example.org"), .chat(jid: "juliet@example.org", body: nil))
        XCTAssertEqual(XMPPLinkRoute.withoutQuery("xmpp://romeo@example.net/juliet@example.org"), .chat(jid: "juliet@example.org", body: nil))
        XCTAssertEqual(XMPPLinkRoute.withoutQuery("xmpp:juliet%40example.org/phone"), .chat(jid: "juliet@example.org", body: nil))
        XCTAssertNil(XMPPLinkRoute.withoutQuery("xmpp:juliet@example.org?bogus"), "a query libtacky refused is not read here")
        XCTAssertNil(XMPPLinkRoute.withoutQuery("https://example.org"))
        XCTAssertNil(XMPPLinkRoute.withoutQuery("xmpp:"))
    }

    func testResolveAsksTheBackendAndFallsBackToAPlainAddress() async throws {
        let (backend, transport) = try await makeBackend()
        let api = TackyAPI(backend: backend)
        transport.onSend = { [weak transport] frame in
            guard let transport, let token = frame.token, frame.module == "account", frame.method == "parse_uri" else { return }
            if frame.args["uri"].stringValue.contains("?join") {
                transport.answer(token, [
                    "action": "join", "jid": "room@conference.example.org", "domain": "conference.example.org",
                    "username": "room", "name": "", "preauth": "", "ibr": false, "params": ["password": "s3"]
                ])
            } else {
                transport.fail(token, "not a link libtacky reads")
            }
        }

        let join = try await XMPPLinkRoute.resolve(" xmpp:room@conference.example.org?join;password=s3 ") { try await api.accountParseUri($0) }
        XCTAssertEqual(join, .join(room: "room@conference.example.org", password: "s3", uri: "xmpp:room@conference.example.org?join;password=s3"))
        XCTAssertEqual(transport.last("account", "parse_uri")?.args, ["uri": "xmpp:room@conference.example.org?join;password=s3"])

        let plain = try await XMPPLinkRoute.resolve("xmpp:juliet@example.org") { try await api.accountParseUri($0) }
        XCTAssertEqual(plain, .chat(jid: "juliet@example.org", body: nil))

        let garbage = try await XMPPLinkRoute.resolve("xmpp:juliet@example.org?frobnicate") { try await api.accountParseUri($0) }
        XCTAssertNil(garbage)

        let calls = transport.calls("account", "parse_uri").count
        let notALink = try await XMPPLinkRoute.resolve("mailto:juliet@example.org") { try await api.accountParseUri($0) }
        XCTAssertNil(notALink)
        XCTAssertEqual(transport.calls("account", "parse_uri").count, calls, "only an xmpp: link is asked about")
    }

    func testALinkTheBackendCouldNotBeAskedAboutIsNotCalledNoLink() async {
        do {
            _ = try await XMPPLinkRoute.resolve("xmpp:juliet@example.org?message;body=hi") { _ in throw TackyError.notRunning }
            XCTFail("a backend that did not answer is no refusal")
        } catch {
            XCTAssertEqual(error as? TackyError, .notRunning)
        }
        do {
            _ = try await XMPPLinkRoute.resolve("xmpp:juliet@example.org") { _ in throw TackyError.timeout(module: "account", method: "parse_uri") }
            XCTFail("nor is a timeout")
        } catch {
            XCTAssertNotNil(error as? TackyError)
        }
    }

    // MARK: - The account

    func testTheAuthorityNamesTheAccount() throws {
        XCTAssertEqual(XMPPLinkRoute.authority("xmpp://Romeo@Example.net/juliet@example.org?message"), try BareJID("romeo@example.net"))
        XCTAssertEqual(XMPPLinkRoute.authority("xmpp://romeo%40example.net/juliet@example.org"), try BareJID("romeo@example.net"))
        XCTAssertNil(XMPPLinkRoute.authority("xmpp:juliet@example.org"))
        XCTAssertNil(XMPPLinkRoute.authority("xmpp:///juliet@example.org"))
    }

    func testALinkActsFromTheAccountThatKnowsTheAddress() throws {
        let alice = try BareJID("a@x.org")
        let bob = try BareJID("b@y.org")
        let carol = try BareJID("c@z.org")
        func candidate(_ account: BareJID, connected: Bool = true, knows: Bool = false) -> XMPPLinkOwner.Candidate {
            XMPPLinkOwner.Candidate(account: account, connected: connected, knows: knows)
        }
        // Juliet is b@y's: not the alphabetically first account.
        XCTAssertEqual(XMPPLinkOwner.pick([candidate(alice), candidate(bob, knows: true)], authority: nil), bob)
        // The link's authority, when it is an account here, comes first.
        XCTAssertEqual(XMPPLinkOwner.pick([candidate(alice), candidate(bob, knows: true)], authority: alice), alice)
        XCTAssertEqual(XMPPLinkOwner.pick([candidate(alice), candidate(bob, knows: true)], authority: carol), bob, "not one of ours")
        // Nobody knows them: the first connected, else the first.
        XCTAssertEqual(XMPPLinkOwner.pick([candidate(alice, connected: false), candidate(bob), candidate(carol)], authority: nil), bob)
        XCTAssertEqual(XMPPLinkOwner.pick([candidate(bob, connected: false), candidate(alice, connected: false)], authority: nil), alice)
        XCTAssertEqual(
            XMPPLinkOwner.pick([candidate(alice, knows: true), candidate(bob, connected: false, knows: true)], authority: nil),
            alice,
            "of two that know them, the connected one"
        )
        XCTAssertNil(XMPPLinkOwner.pick([], authority: alice))
    }

    // MARK: - The inbox

    func testTheInboxHoldsTheNewestXmppLinkUntilTaken() throws {
        let inbox = XMPPLinkInbox()
        XCTAssertFalse(inbox.receive(text: "https://example.org"))
        XCTAssertNil(inbox.pending)

        inbox.receive(try XCTUnwrap(URL(string: "xmpp:juliet@example.org?message;body=hi%20there")))
        let first = try XCTUnwrap(inbox.pending)
        XCTAssertEqual(first.uri, "xmpp:juliet@example.org?message;body=hi%20there", "the link as it came, for libtacky to decode")
        XCTAssertFalse(first.quiet)

        XCTAssertTrue(inbox.receive(text: " XMPP:romeo@example.net "))
        let second = try XCTUnwrap(inbox.pending)
        XCTAssertEqual(second.uri, "XMPP:romeo@example.net")

        inbox.take(first.id)
        XCTAssertEqual(inbox.pending?.id, second.id, "taking an older link leaves the newer one")
        inbox.hush(second.id)
        XCTAssertEqual(inbox.pending?.quiet, true, "explained once, kept")
        inbox.take(second.id)
        XCTAssertNil(inbox.pending)
    }
}
