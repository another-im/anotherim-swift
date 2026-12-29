import SwiftUI

/// Certificates that do not verify (libtacky's account.tcl, CERTPIN).
///
/// When an account's connection -- or one of its HTTPS transfers -- refuses
/// the server's certificate (self-signed or from an unknown issuer, expired
/// or not yet valid, for another name), the backend fails the connect as it
/// always did and says `account CertificateUntrusted`. The root screen then
/// asks (`CertificatePromptSheet`): "Trust this certificate" pins exactly that
/// one for the server until it is removed, "Ignore for 7 days" accepts that
/// same certificate there, and no other, for a week, "Cancel" stores nothing. A
/// certificate that changed under a pin is announced first, as a possible
/// attack, and is not offered the week. The account page lists what is held
/// (`AccountCertificatesSection`), each removable. The TLS handshake's own signature is checked either way;
/// this is the backend's TLS, not the platform's, so it holds for the XMPP
/// connection and for the backend's own HTTPS alike.
///
/// Two other connections ask the same way (CERTPIN extended): a sign-up
/// (`account CertificateUntrusted` with `registration`: `acc` is the domain
/// being signed up at, answered with the same account methods, after which
/// the backend dials the sign-up again and gives the answer to the account
/// added there) and the app's own requests of no account -- the sign-in
/// broker, the directory lookup -- (`setting CertificateUntrusted`, answered
/// with the `setting` methods and listed app-wide under Security).
struct UntrustedCertificate: Equatable, Sendable, Identifiable {
    /// Whose question it is.
    enum Scope: String, Equatable, Sendable {
        case account, registration, app
    }

    let scope: Scope
    /// The account; the domain signed up at for `.registration`; "" for `.app`.
    let account: String
    /// The sign-up session's token (`.registration`), else "".
    let token: String
    /// `xmpp` (the account's connection) or `https` (one of its transfers).
    let source: String
    let host: String
    /// self_signed, unknown_issuer, expired, not_yet_valid, hostname_mismatch, revoked or other.
    let reason: String
    /// The leaf's SHA-256, AB:CD:...
    let sha256: String
    let subject: String
    let issuer: String
    /// Seconds since the epoch; 0 when the certificate could not be read.
    let notBefore: Int64
    let notAfter: Int64
    let detail: String
    /// A pin for this host held another certificate.
    let changed: Bool
    let previousSha256: String
    /// what the previous one was accepted for, as `source`; "" for both or not known
    let previousUse: String
    /// An "ignore for 7 days" for this host has ended.
    let exceptionEnded: Bool

    var id: String { "\(scope.rawValue)|\(account)|\(host)|\(sha256)" }

    /// An `account` event (`registration` makes it a sign-up's), or with
    /// `scope: .app` a `setting` one.
    init(_ args: JSONValue, scope: Scope? = nil) {
        let scope = scope ?? (args["registration"].boolValue ? .registration : .account)
        self.scope = scope
        account = scope == .app ? "" : args["acc"].stringValue
        token = scope == .registration ? args["token"].stringValue : ""
        let source = args["source"].stringValue
        self.source = source.isEmpty ? (scope == .app ? "https" : "xmpp") : source
        host = args["host"].stringValue
        reason = args["reason"].stringValue
        sha256 = args["sha256"].stringValue
        subject = args["subject"].stringValue
        issuer = args["issuer"].stringValue
        notBefore = args["not_before"].int64Value
        notAfter = args["not_after"].int64Value
        detail = args["detail"].stringValue
        changed = args["changed"].boolValue
        previousSha256 = args["previous_sha256"].stringValue
        previousUse = args["previous_use"].stringValue
        exceptionEnded = args["exception_ended"].boolValue
    }

    /// a week's exception would accept the certificate an interceptor shows
    var canBeIgnored: Bool { !changed }

    /// the use is named when it is not the one refused now
    var previousTitle: String {
        switch previousUse {
        case "https" where source != "https":
            return String(localized: "Certificates.changed.before.files", defaultValue: "Trusted before, for file transfers:")

        case "xmpp" where source != "xmpp":
            return String(localized: "Certificates.changed.before.connection", defaultValue: "Trusted before, for the connection:")

        default:
            return String(localized: "Certificates.changed.before", defaultValue: "Trusted before:")
        }
    }

    /// Why it was refused, in a sentence.
    var reasonText: String {
        switch reason {
        case "self_signed":
            return String(localized: "Certificates.reason.selfSigned", defaultValue: "The certificate is self-signed: no trusted authority vouches for it")

        case "unknown_issuer":
            return String(localized: "Certificates.reason.unknownIssuer", defaultValue: "The certificate was issued by an authority your system does not trust")

        case "expired":
            return String(localized: "Certificates.reason.expired", defaultValue: "The certificate has expired")

        case "not_yet_valid":
            return String(localized: "Certificates.reason.notYetValid", defaultValue: "The certificate is not valid yet")

        case "hostname_mismatch":
            return String(localized: "Certificates.reason.hostname", defaultValue: "The certificate is for a different server name")

        case "revoked":
            return String(localized: "Certificates.reason.revoked", defaultValue: "The certificate has been revoked")

        default:
            return String(localized: "Certificates.reason.other", defaultValue: "The certificate could not be verified")
        }
    }
}

/// A day of a certificate's validity, as the device's locale writes it.
func certificateDate(_ seconds: Int64) -> String {
    guard seconds > 0 else { return "" }
    return Date(timeIntervalSince1970: TimeInterval(seconds)).formatted(date: .abbreviated, time: .omitted)
}

extension TackyTypes.CertificateTrust: Identifiable {
    /// a host is listed once for each use it has a certificate pinned for
    var id: String { "\(host)|\(pinUse)" }
}

/// The account page's list of accepted certificates: per server, the pinned
/// fingerprint and/or the end of an "ignore for 7 days", each removable.
/// With no account it is the app's own list (`setting certificates`), shown
/// under Security.
@MainActor
final class AccountCertificatesModel: ObservableObject {
    @Published private(set) var entries: [TackyTypes.CertificateTrust] = []
    @Published var error: String?

    private let env: AppEnvironment
    let account: BareJID?

    init(env: AppEnvironment, account: BareJID?) {
        self.env = env
        self.account = account
    }

    func reload() async {
        do {
            if let account {
                entries = try await env.api().accountCertificates(account.rawValue)
            } else {
                entries = try await env.api().settingCertificates()
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    func isListedTwice(_ host: String) -> Bool {
        entries.count { $0.host == host } > 1
    }

    /// forgets everything accepted for the host: the backend cannot forget one use
    func remove(host: String) async {
        do {
            if let account {
                try await env.api().accountUntrustCertificate(account.rawValue, host: host)
            } else {
                try await env.api().settingUntrustCertificate(host: host)
            }
        } catch {
            self.error = error.localizedDescription
        }
        await reload()
    }

    /// a pin's use is named only where the host is listed twice
    func summary(_ entry: TackyTypes.CertificateTrust) -> String {
        var parts: [String] = []
        if !entry.sha256.isEmpty {
            parts.append(pinned(entry))
        }
        if entry.ignoreUntil > 0 {
            let date = certificateDate(entry.ignoreUntil)
            parts.append(entry.expired
                ? String(localized: "Certificates.summary.ended", defaultValue: "Ignoring errors ended \(date)")
                : String(localized: "Certificates.summary.until", defaultValue: "Errors ignored until \(date)"))
        }
        return parts.joined(separator: " · ")
    }

    private func pinned(_ entry: TackyTypes.CertificateTrust) -> String {
        guard isListedTwice(entry.host) else {
            return String(localized: "Certificates.summary.pinned", defaultValue: "Trusted certificate \(entry.sha256)")
        }
        return entry.pinUse == "https"
            ? String(localized: "Certificates.summary.pinned.files", defaultValue: "Trusted certificate for file transfers \(entry.sha256)")
            : String(localized: "Certificates.summary.pinned.connection", defaultValue: "Trusted certificate for the connection \(entry.sha256)")
    }
}
