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
/// attack. The account page lists what is held (`AccountCertificatesSection`),
/// each removable. The TLS handshake's own signature is checked either way;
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
        exceptionEnded = args["exception_ended"].boolValue
    }

    /// Why it was refused, in a sentence.
    var reasonText: String {
        switch reason {
        case "self_signed":
            return String(localized: "Certificates.reason.selfSigned", defaultValue: "The certificate is self-signed: no authority your system trusts vouches for it.")

        case "unknown_issuer":
            return String(localized: "Certificates.reason.unknownIssuer", defaultValue: "The certificate was issued by an authority your system does not trust.")

        case "expired":
            return String(localized: "Certificates.reason.expired", defaultValue: "The certificate has expired.")

        case "not_yet_valid":
            return String(localized: "Certificates.reason.notYetValid", defaultValue: "The certificate is not valid yet.")

        case "hostname_mismatch":
            return String(localized: "Certificates.reason.hostname", defaultValue: "The certificate is for a different server name.")

        case "revoked":
            return String(localized: "Certificates.reason.revoked", defaultValue: "The certificate has been revoked.")

        default:
            return String(localized: "Certificates.reason.other", defaultValue: "The certificate could not be verified.")
        }
    }
}

/// A day of a certificate's validity, as the device's locale writes it.
func certificateDate(_ seconds: Int64) -> String {
    guard seconds > 0 else { return "" }
    return Date(timeIntervalSince1970: TimeInterval(seconds)).formatted(date: .abbreviated, time: .omitted)
}

/// The question a refused certificate asks, over the root screen.
struct CertificatePromptSheet: View {
    @EnvironmentObject private var env: AppEnvironment
    let certificate: UntrustedCertificate
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                if certificate.changed {
                    Section {
                        VStack(alignment: .leading, spacing: 6) {
                            Label(
                                String(localized: "Certificates.changed.title", defaultValue: "Warning: this is not the certificate you trusted for this server."),
                                systemImage: "exclamationmark.octagon.fill"
                            )
                            .font(SharedStyle.Fonts.body2)
                            .foregroundStyle(SharedStyle.Colors.Status.red)
                            Text(String(
                                localized: "Certificates.changed.body",
                                defaultValue: "Someone may be intercepting the connection. Do not continue unless you know the server’s certificate was replaced."
                            ))
                            .font(SharedStyle.Fonts.body3)
                            if !certificate.previousSha256.isEmpty {
                                Text(String(localized: "Certificates.changed.before", defaultValue: "Trusted before:"))
                                    .font(SharedStyle.Fonts.body3)
                                Text(certificate.previousSha256)
                                    .font(.system(.caption, design: .monospaced))
                                    .textSelection(.enabled)
                            }
                        }
                    }
                }

                Section {
                    Text(lead)
                        .font(SharedStyle.Fonts.body3)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Section {
                    row(String(localized: "Certificates.server", defaultValue: "Server"), certificate.host)
                    if !certificate.subject.isEmpty {
                        row(String(localized: "Certificates.subject", defaultValue: "Issued to"), certificate.subject)
                    }
                    if !certificate.issuer.isEmpty {
                        row(String(localized: "Certificates.issuer", defaultValue: "Issued by"), certificate.issuer)
                    }
                    if certificate.notBefore > 0 || certificate.notAfter > 0 {
                        row(
                            String(localized: "Certificates.valid", defaultValue: "Valid"),
                            "\(certificateDate(certificate.notBefore)) – \(certificateDate(certificate.notAfter))"
                        )
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("SHA-256")
                            .font(SharedStyle.Fonts.body3)
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                        Text(certificate.sha256)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                    }
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        if certificate.exceptionEnded {
                            Text(String(
                                localized: "Certificates.ended",
                                defaultValue: "The seven days you chose to ignore certificate errors for this server are over."
                            ))
                        }
                        Text(String(
                            localized: "Certificates.compare",
                            defaultValue: "Compare the fingerprint with the one the server’s administrator gives you before you trust it."
                        ))
                    }
                }

                if let error {
                    Section {
                        Text(error)
                            .foregroundStyle(SharedStyle.Colors.Status.red)
                    }
                }

                Section {
                    Button(role: certificate.changed ? .destructive : nil) {
                        answer { try await env.trustPendingCertificate(certificate) }
                    } label: {
                        Text(String(localized: "Certificates.trust", defaultValue: "Trust this certificate"))
                    }
                    .disabled(busy)
                    Button {
                        answer { try await env.ignorePendingCertificate(certificate) }
                    } label: {
                        Text(String(localized: "Certificates.ignore", defaultValue: "Ignore for 7 days"))
                    }
                    .disabled(busy)
                }
            }
            .navigationTitle(certificate.changed
                ? String(localized: "Certificates.changed.heading", defaultValue: "Certificate changed")
                : String(localized: "Certificates.heading", defaultValue: "Untrusted certificate"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "Certificates.cancel", defaultValue: "Cancel")) {
                        env.dismissPendingCertificate()
                    }
                }
            }
        }
        .interactiveDismissDisabled(busy)
    }

    private var lead: String {
        let what: String
        switch certificate.scope {
        case .app:
            what = String(
                localized: "Certificates.lead.app",
                defaultValue: "another.im could not verify the certificate of \(certificate.host)."
            )

        case .registration:
            what = String(
                localized: "Certificates.lead.registration",
                defaultValue: "Signing up at \(certificate.account) could not connect securely to \(certificate.host)."
            )

        case .account:
            what = certificate.source == "https"
            ? String(
                localized: "Certificates.lead.https",
                defaultValue: "A file transfer of \(certificate.account) could not verify the certificate of \(certificate.host)."
            )
            : String(
                localized: "Certificates.lead.xmpp",
                defaultValue: "\(certificate.account) could not connect securely to \(certificate.host)."
            )
        }
        return "\(what) \(certificate.reasonText)"
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
                .foregroundStyle(SharedStyle.Colors.Text.sub)
            Spacer()
            Text(value)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
        .font(SharedStyle.Fonts.body3)
    }

    private func answer(_ run: @escaping () async throws -> Void) {
        busy = true
        error = nil
        Task { @MainActor in
            do {
                try await run()
            } catch {
                self.error = error.localizedDescription
            }
            busy = false
        }
    }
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

    static func summary(_ entry: TackyTypes.CertificateTrust) -> String {
        var parts: [String] = []
        if !entry.sha256.isEmpty {
            parts.append(String(localized: "Certificates.summary.pinned", defaultValue: "Trusted certificate \(entry.sha256)"))
        }
        if entry.ignoreUntil > 0 {
            let date = certificateDate(entry.ignoreUntil)
            parts.append(entry.expired
                ? String(localized: "Certificates.summary.ended", defaultValue: "Ignoring errors ended \(date)")
                : String(localized: "Certificates.summary.until", defaultValue: "Errors ignored until \(date)"))
        }
        return parts.joined(separator: " · ")
    }
}

struct AccountCertificatesSection: View {
    @StateObject private var model: AccountCertificatesModel
    @EnvironmentObject private var env: AppEnvironment
    @State private var removing: String?

    /// `account: nil` is the app's list (Security settings).
    init(env: AppEnvironment, account: BareJID?) {
        _model = StateObject(wrappedValue: AccountCertificatesModel(env: env, account: account))
    }

    var body: some View {
        Section {
            if model.entries.isEmpty {
                Text(String(localized: "Certificates.none", defaultValue: "None."))
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
            }
            ForEach(model.entries, id: \.host) { entry in
                VStack(alignment: .leading, spacing: 4) {
                    Text(entry.host)
                        .font(SharedStyle.Fonts.body2)
                    Text(AccountCertificatesModel.summary(entry))
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                }
                .swipeActions {
                    Button(role: .destructive) {
                        removing = entry.host
                    } label: {
                        Text(String(localized: "Certificates.remove", defaultValue: "Remove"))
                    }
                }
            }
            if let error = model.error {
                Text(error)
                    .foregroundStyle(SharedStyle.Colors.Status.red)
            }
        } header: {
            Text(String(localized: "Certificates.section", defaultValue: "Certificates"))
        } footer: {
            if model.account == nil {
                Text(String(
                    localized: "Certificates.section.footer.app",
                    defaultValue: "Server certificates you chose to accept for sign-in and directory lookups although they could not be verified. Each account keeps its own on its Security page."
                ))
            } else {
                Text(String(
                    localized: "Certificates.section.footer",
                    defaultValue: "Server certificates you chose to accept although they could not be verified."
                ))
            }
        }
        .task { await model.reload() }
        // An answer to the prompt changes the list.
        .onChange(of: env.pendingCertificate) { _, _ in
            Task { await model.reload() }
        }
        .confirmationDialog(
            String(localized: "Certificates.remove.title", defaultValue: "Stop trusting this certificate?"),
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            titleVisibility: .visible
        ) {
            Button(String(localized: "Certificates.remove", defaultValue: "Remove"), role: .destructive) {
                if let host = removing {
                    Task { await model.remove(host: host) }
                }
                removing = nil
            }
        } message: {
            Text(String(
                localized: "Certificates.remove.body",
                defaultValue: "The next time the server is connected to, its certificate is checked as any other."
            ))
        }
    }
}
