import SwiftUI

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
                        answer { try await env.trustPendingCertificate() }
                    } label: {
                        Text(String(localized: "Certificates.trust", defaultValue: "Trust this certificate"))
                    }
                    .disabled(busy)
                    Button {
                        answer { try await env.ignorePendingCertificate() }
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
