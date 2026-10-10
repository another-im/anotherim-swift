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
}
