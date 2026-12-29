@testable import AnotherIM
import XCTest

/// `account CertificateUntrusted` read into the app's vocabulary (CERTPIN,
/// Features/Certificates): the facts the prompt shows, and the queue the
/// root screen asks from.
@MainActor
final class CertificatesTests: XCTestCase {
    private let sha = Array(repeating: "AB", count: 32).joined(separator: ":")

    private func event(_ extra: [String: JSONValue] = [:]) -> TackyEvent {
        var args: [String: JSONValue] = [
            "acc": "me@example.org", "source": "xmpp", "host": "example.org",
            "reason": "self_signed", "sha256": .string(sha),
            "subject": "CN=example.org", "issuer": "CN=example.org",
            "not_before": 1_700_000_000, "not_after": 1_800_000_000,
            "detail": "invalid peer certificate: UnknownIssuer",
            "changed": false, "previous_sha256": "", "exception_ended": false
        ]
        for (key, value) in extra { args[key] = value }
        return TackyEvent(module: "account", name: "<CertificateUntrusted>", args: .object(args))
    }

    func testTheEventCarriesWhatTheUserNeedsToDecide() {
        guard case .certificateUntrusted(let cert) = XMPPEvent(event()).kind else {
            return XCTFail("not read as a refused certificate")
        }
        XCTAssertEqual(cert.account, "me@example.org")
        XCTAssertEqual(cert.host, "example.org")
        XCTAssertEqual(cert.sha256, sha)
        XCTAssertEqual(cert.notAfter, 1_800_000_000)
        XCTAssertFalse(cert.changed)
        XCTAssertTrue(cert.reasonText.contains("self-signed"))
    }

    func testAChangedCertificateNamesThePinItReplaced() {
        guard case .certificateUntrusted(let cert) = XMPPEvent(event(["changed": true, "previous_sha256": "CD:CD"])).kind else {
            return XCTFail("not read as a refused certificate")
        }
        XCTAssertTrue(cert.changed)
        XCTAssertEqual(cert.previousSha256, "CD:CD")
    }

    func testTheSameServerAskedTwiceIsOneQuestionAndDismissGoesToTheNext() {
        let env = AppEnvironment.makeForTesting(transport: FakeTransport())
        let first = UntrustedCertificate(event().args)
        let again = UntrustedCertificate(event(["reason": "expired"]).args)
        let other = UntrustedCertificate(event(["host": "upload.example.org"]).args)
        env.noteUntrustedCertificate(first)
        env.noteUntrustedCertificate(other)
        env.noteUntrustedCertificate(again)
        XCTAssertEqual(env.pendingCertificate?.reason, "expired")
        env.dismissPendingCertificate()
        XCTAssertEqual(env.pendingCertificate?.host, "upload.example.org")
        env.dismissPendingCertificate()
        XCTAssertNil(env.pendingCertificate)
    }

    func testAnAnswerClosesOnlyTheQuestionItAnswered() {
        let env = AppEnvironment.makeForTesting(transport: FakeTransport())
        let asked = UntrustedCertificate(event().args)
        let other = UntrustedCertificate(event(["host": "upload.example.org"]).args)
        let changed = UntrustedCertificate(event([
            "sha256": .string(Array(repeating: "CD", count: 32).joined(separator: ":")),
            "changed": true, "previous_sha256": .string(sha)
        ]).args)
        env.noteUntrustedCertificate(asked)
        env.noteUntrustedCertificate(other)
        // The reconnect the answer caused met a changed certificate before the answer returned.
        env.noteUntrustedCertificate(changed)
        env.finishAnsweredCertificate(asked)
        XCTAssertEqual(env.pendingCertificate, changed)
        env.finishAnsweredCertificate(changed)
        XCTAssertEqual(env.pendingCertificate?.host, "upload.example.org")
    }

    func testASignUpsQuestionIsTheDomainsAndKeepsItsToken() {
        guard case .certificateUntrusted(let cert) = XMPPEvent(event(["acc": "example.org", "registration": true, "token": "t1"])).kind else {
            return XCTFail("not read as a refused certificate")
        }
        XCTAssertEqual(cert.scope, .registration)
        XCTAssertEqual(cert.account, "example.org")
        XCTAssertEqual(cert.token, "t1")
    }

    func testTheAppsOwnRequestHasNoAccount() {
        var refused = event(["source": "https", "host": "sso.example.org"])
        refused = TackyEvent(module: "setting", name: "<CertificateUntrusted>", args: refused.args)
        guard case .certificateUntrusted(let cert) = XMPPEvent(refused).kind else {
            return XCTFail("not read as a refused certificate")
        }
        XCTAssertEqual(cert.scope, .app)
        XCTAssertEqual(cert.account, "")
        XCTAssertEqual(cert.host, "sso.example.org")
    }

    func testTheThreeScopesAboutOneHostAreThreeQuestions() {
        let env = AppEnvironment.makeForTesting(transport: FakeTransport())
        env.noteUntrustedCertificate(UntrustedCertificate(event(["acc": "example.org"]).args))
        env.noteUntrustedCertificate(UntrustedCertificate(event(["acc": "example.org", "registration": true]).args))
        env.noteUntrustedCertificate(UntrustedCertificate(event().args, scope: .app))
        var seen: [UntrustedCertificate.Scope] = []
        while let cert = env.pendingCertificate {
            seen.append(cert.scope)
            env.dismissPendingCertificate()
        }
        XCTAssertEqual(seen, [.account, .registration, .app])
    }

    private func changed(from use: String, to source: String) -> UntrustedCertificate {
        UntrustedCertificate(event(["changed": true, "previous_sha256": "CD:CD", "previous_use": .string(use), "source": .string(source)]).args)
    }

    func testThePreviousCertificatesUseIsNamedOnlyWhenItIsTheOther() {
        XCTAssertEqual(changed(from: "https", to: "xmpp").previousTitle, "Trusted before, for file transfers:")
        XCTAssertEqual(changed(from: "xmpp", to: "https").previousTitle, "Trusted before, for the connection:")
        XCTAssertEqual(changed(from: "xmpp", to: "xmpp").previousTitle, "Trusted before:")
        XCTAssertEqual(changed(from: "https", to: "https").previousTitle, "Trusted before:")
        XCTAssertEqual(changed(from: "", to: "xmpp").previousTitle, "Trusted before:")
    }

    func testOnlyACertificateSeenForTheFirstTimeCanBeIgnored() {
        XCTAssertTrue(UntrustedCertificate(event().args).canBeIgnored)
        XCTAssertTrue(UntrustedCertificate(event(["exception_ended": true]).args).canBeIgnored)
        XCTAssertFalse(changed(from: "", to: "xmpp").canBeIgnored)
        XCTAssertFalse(changed(from: "https", to: "xmpp").canBeIgnored)
    }

    func testAHostListedForEachUseIsTwoRowsAndRemovingForgetsTheHost() async throws {
        let transport = FakeTransport()
        let trusted = { (host: String, use: String, sha: String) -> JSONValue in
            ["host": .string(host), "pin_use": .string(use), "sha256": .string(sha), "trusted_at": 1, "ignore_until": 0, "ignored_at": 0, "ignore_sha256": "", "expired": false]
        }
        let listed: JSONValue = [trusted("example.org", "xmpp", "AB"), trusted("example.org", "https", "CD"), trusted("other.example", "https", "EF")]
        transport.answerRequests { frame in
            switch "\(frame.module) \(frame.method)" {
            case "storage status": "unlocked"
            case "account certificates": listed
            default: ""
            }
        }
        let env = AppEnvironment.makeForTesting(transport: transport)
        await env.bootstrap()
        let model = AccountCertificatesModel(env: env, account: try BareJID("me@example.org"))
        await model.reload()
        XCTAssertEqual(Set(model.entries.map(\.id)).count, 3)
        XCTAssertEqual(model.entries.map(model.summary), [
            "Trusted certificate for the connection AB", "Trusted certificate for file transfers CD", "Trusted certificate EF"
        ])
        XCTAssertTrue(model.isListedTwice("example.org"))
        XCTAssertFalse(model.isListedTwice("other.example"))

        await model.remove(host: "example.org")
        XCTAssertEqual(transport.last("account", "untrust_certificate")?.args, ["acc": "me@example.org", "host": "example.org"])
        XCTAssertEqual(transport.calls("account", "certificates").count, 2)
    }
}
