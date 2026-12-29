import SwiftUI

/// The question a refused certificate asks, over the root screen: a changed certificate's warning first, what
/// failed and where, the certificate's fields and fingerprint to compare, then Trust (red when it changed) and,
/// for one seen for the first time, Ignore for 7 days. Cancel at the leading edge leaves the question queued.
struct CertificatePromptSheet: View {
    @EnvironmentObject private var env: AppEnvironment
    let certificate: UntrustedCertificate
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            KitForm {
                if certificate.changed {
                    Section {
                        LockNotice(
                            text: String(localized: "Certificates.changed.title", defaultValue: "Warning: this is not the certificate you trusted for this server"),
                            systemImage: "exclamationmark.octagon.fill",
                            tint: SharedStyle.Colors.Status.red
                        )
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                        Text(String(
                            localized: "Certificates.changed.body",
                            defaultValue: "Someone may be intercepting the connection. Do not continue unless you know the server’s certificate was replaced"
                        ))
                        .font(SharedStyle.Fonts.subheadline)
                        if !certificate.previousSha256.isEmpty {
                            KitValueRow(
                                title: certificate.previousTitle,
                                value: certificate.previousSha256,
                                isMonospaced: true
                            )
                        }
                    }
                }

                Section {
                    Text(lead)
                        .font(SharedStyle.Fonts.body)
                        .fixedSize(horizontal: false, vertical: true)
                }

                KitSection(note: footnote) {
                    KitValueRow(title: String(localized: "Certificates.server", defaultValue: "Server"), value: certificate.host)
                    if !certificate.subject.isEmpty {
                        KitValueRow(title: String(localized: "Certificates.subject", defaultValue: "Issued to"), value: certificate.subject)
                    }
                    if !certificate.issuer.isEmpty {
                        KitValueRow(title: String(localized: "Certificates.issuer", defaultValue: "Issued by"), value: certificate.issuer)
                    }
                    if certificate.notBefore > 0 || certificate.notAfter > 0 {
                        KitValueRow(
                            title: String(localized: "Certificates.valid", defaultValue: "Valid"),
                            value: "\(certificateDate(certificate.notBefore)) – \(certificateDate(certificate.notAfter))"
                        )
                    }
                    VStack(alignment: .leading, spacing: SharedStyle.Space.x4) {
                        Text(verbatim: "SHA-256")
                            .font(SharedStyle.Fonts.body)
                        Text(certificate.sha256)
                            .font(SharedStyle.Fonts.subheadline.monospaced())
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                            .textSelection(.enabled)
                    }
                }

                if let error {
                    Section {
                        KitFormError(text: error)
                    }
                }

                Section {
                    KitActionRow(
                        title: String(localized: "Certificates.trust", defaultValue: "Trust this certificate"),
                        role: certificate.changed ? .destructive : nil,
                        isWorking: busy
                    ) {
                        answer { try await env.trustPendingCertificate(certificate) }
                    }
                    if certificate.canBeIgnored {
                        KitActionRow(title: String(localized: "Certificates.ignore", defaultValue: "Ignore for 7 days")) {
                            answer { try await env.ignorePendingCertificate(certificate) }
                        }
                        .disabled(busy)
                    }
                }
            }
            .kitSheetFormBar(
                certificate.changed
                    ? String(localized: "Certificates.changed.heading", defaultValue: "Certificate changed")
                    : String(localized: "Certificates.heading", defaultValue: "Untrusted certificate"),
                cancelTitle: String(localized: "Certificates.cancel", defaultValue: "Cancel"),
                onCancel: { env.dismissPendingCertificate() }
            )
        }
        .interactiveDismissDisabled(busy)
    }

    private var footnote: String {
        var lines: [String] = []
        if certificate.exceptionEnded {
            lines.append(String(localized: "Certificates.ended", defaultValue: "The 7 days of ignoring this server’s certificate errors are over"))
        }
        lines.append(String(localized: "Certificates.compare", defaultValue: "Before trusting, compare the fingerprint with the server administrator’s"))
        return lines.joined(separator: "\n")
    }

    private var lead: String {
        let what: String
        switch certificate.scope {
        case .app:
            what = String(localized: "Certificates.lead.app", defaultValue: "another.im could not verify the certificate of \(certificate.host).")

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
                : String(localized: "Certificates.lead.xmpp", defaultValue: "\(certificate.account) could not connect securely to \(certificate.host).")
        }
        return "\(what) \(certificate.reasonText)"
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
