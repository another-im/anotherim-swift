import AnotherDesign
import AnotherModels
import AnotherModelsFixtures
import SecurityCore
import SwiftUI

/// The certificates accepted although they did not verify, each removable:
/// an account's, or with no account the app's own (sign-in, directory). A
/// section, for a settings form.
public struct CertificatesSection: View {
    @State private var model: CertificatesModel
    @State private var removing: String?

    public init(account: String?, client: SecurityClient) {
        _model = State(initialValue: CertificatesModel(account: account, client: client))
    }

    public var body: some View {
        Section {
            ForEach(model.entries) { entry in
                VStack(alignment: .leading, spacing: Space.tight) {
                    Text(verbatim: entry.host)
                    summary(entry).font(.footnote).foregroundStyle(.secondary).textSelection(.enabled)
                }
                .accessibilityIdentifier("security.certificate.\(entry.host)")
                // Asks first: a destructive role would take the row away before the answer.
                .swipeActions(allowsFullSwipe: false) {
                    Button { removing = entry.host } label: { Label { Text("Remove", bundle: .module) } icon: { Image(systemName: "trash") } }
                        .tint(.red)
                }
                .contextMenu { removeButton(entry.host) }
            }
            if model.entries.isEmpty {
                Text("None", bundle: .module).foregroundStyle(.secondary)
            }
        } header: {
            // The header is always there; a modifier on the section would go to each row.
            // Read once: the list may make its header anew, and a reading each time never ends.
            Text("Certificates", bundle: .module)
                .task { if !model.isLoaded { await model.reload() } }
        } footer: {
            if model.account == nil {
                Text("Server certificates you accepted for sign-in and directory lookups although they could not be verified. Each account keeps its own under its Security.", bundle: .module)
            } else {
                Text("Server certificates you accepted although they could not be verified.", bundle: .module)
            }
        }
        .confirmationDialog(
            Text("Stop trusting this certificate?", bundle: .module),
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible, presenting: removing
        ) { host in
            Button(role: .destructive) { Task { await model.untrust(host) } } label: { Text("Remove", bundle: .module) }
        } message: { _ in
            Text("The next time the server is connected to, its certificate is checked as any other.", bundle: .module)
        }
    }

    private func removeButton(_ host: String) -> some View {
        Button(role: .destructive) { removing = host } label: { Label { Text("Remove", bundle: .module) } icon: { Image(systemName: "trash") } }
    }

    private func summary(_ entry: AcceptedCertificate) -> Text {
        var parts: [Text] = []
        if !entry.sha256.isEmpty { parts.append(Text("Trusted certificate \(entry.sha256)", bundle: .module)) }
        if let until = entry.ignoreUntil {
            let day = until.formatted(date: .abbreviated, time: .omitted)
            parts.append(entry.ignoreEnded ? Text("Ignoring errors ended \(day)", bundle: .module) : Text("Errors ignored until \(day)", bundle: .module))
        }
        return parts.dropFirst().reduce(parts.first ?? Text(verbatim: "")) { $0 + Text(verbatim: " · ") + $1 }
    }
}

/// The question a certificate that did not verify asks: what it is, why it
/// failed, and trust it, ignore errors there for seven days, or cancel. A
/// certificate that replaced the one trusted before says so first.
public struct CertificatePromptView: View {
    @State private var model: CertificatePromptModel
    let onCancel: () -> Void
    let onDone: () -> Void

    /// `onDone`: the backend took the answer.
    public init(model: CertificatePromptModel, onCancel: @escaping () -> Void, onDone: @escaping () -> Void = {}) {
        _model = State(initialValue: model)
        (self.onCancel, self.onDone) = (onCancel, onDone)
    }

    private var question: CertificateQuestion { model.question }

    public var body: some View {
        NavigationStack {
            Form {
                if question.changed { changed }
                Section {
                    lead + Text(verbatim: " ") + reason
                }
                details
                if let error = model.error {
                    Section { Text(verbatim: error).foregroundStyle(.negative) }
                }
                Section {
                    Button(role: question.changed ? .destructive : nil) { Task { await model.answer(.trust) } } label: {
                        Text("Trust This Certificate", bundle: .module)
                    }
                    .accessibilityIdentifier("security.certificate.trust")
                    Button { Task { await model.answer(.ignoreErrors) } } label: {
                        Text("Ignore Errors for 7 Days", bundle: .module)
                    }
                    .accessibilityIdentifier("security.certificate.ignore")
                }
                .disabled(model.isWorking)
            }
            .formStyle(.grouped)
            .navigationTitle(question.changed ? Text("Certificate Changed", bundle: .module) : Text("Untrusted Certificate", bundle: .module))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(action: onCancel) { Text("Cancel", bundle: .module) }
                        .accessibilityIdentifier("security.certificate.cancel")
                }
            }
        }
        .interactiveDismissDisabled(model.isWorking)
        .onChange(of: model.isDone) { _, done in if done { onDone() } }
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 540)
        #endif
    }

    private var changed: some View {
        Section {
            Label {
                Text("This is not the certificate you trusted for this server.", bundle: .module).font(.headline)
            } icon: {
                Image(systemName: "exclamationmark.octagon.fill")
            }
            .foregroundStyle(.negative)
            Text("Someone may be intercepting the connection. Do not continue unless you know the server's certificate was replaced.", bundle: .module)
            if !question.previousSha256.isEmpty {
                LabeledContent {
                    Text(verbatim: question.previousSha256).font(.caption.monospaced()).textSelection(.enabled)
                } label: {
                    Text("Trusted before", bundle: .module)
                }
            }
        }
    }

    private var lead: Text {
        switch question.scope {
        case .app: Text("another.im could not verify the certificate of \(question.host).", bundle: .module)
        case .registration: Text("Signing up at \(question.account) could not connect securely to \(question.host).", bundle: .module)
        case .account where question.isTransfer: Text("A file transfer of \(question.account) could not verify the certificate of \(question.host).", bundle: .module)
        case .account: Text("\(question.account) could not connect securely to \(question.host).", bundle: .module)
        }
    }

    private var reason: Text {
        switch question.reason {
        case .selfSigned: Text("The certificate is self-signed: no authority your system trusts vouches for it.", bundle: .module)
        case .unknownIssuer: Text("The certificate was issued by an authority your system does not trust.", bundle: .module)
        case .expired: Text("The certificate has expired.", bundle: .module)
        case .notYetValid: Text("The certificate is not valid yet.", bundle: .module)
        case .hostnameMismatch: Text("The certificate is for a different server name.", bundle: .module)
        case .revoked: Text("The certificate has been revoked.", bundle: .module)
        case .other: Text("The certificate could not be verified.", bundle: .module)
        }
    }

    private var details: some View {
        Section {
            LabeledContent { Text(verbatim: question.host) } label: { Text("Server", bundle: .module) }
            if !question.subject.isEmpty {
                LabeledContent { Text(verbatim: question.subject) } label: { Text("Issued to", bundle: .module) }
            }
            if !question.issuer.isEmpty {
                LabeledContent { Text(verbatim: question.issuer) } label: { Text("Issued by", bundle: .module) }
            }
            if let from = question.validFrom, let until = question.validUntil {
                LabeledContent {
                    Text(verbatim: "\(from.formatted(date: .abbreviated, time: .omitted)) – \(until.formatted(date: .abbreviated, time: .omitted))")
                } label: {
                    Text("Valid", bundle: .module)
                }
            }
            VStack(alignment: .leading, spacing: Space.tight) {
                Text(verbatim: "SHA-256").foregroundStyle(.secondary)
                Text(verbatim: question.sha256).font(.caption.monospaced()).textSelection(.enabled)
            }
        } footer: {
            VStack(alignment: .leading, spacing: Space.small) {
                if question.exceptionEnded {
                    Text("The seven days you chose to ignore certificate errors for this server are over.", bundle: .module)
                }
                Text("Compare the fingerprint with the one the server's administrator gives you before you trust it.", bundle: .module)
            }
        }
    }
}

public extension View {
    /// Ask about each certificate that did not verify, as the client brings
    /// them, one at a time over this view.
    func certificatePrompt(_ client: SecurityClient) -> some View {
        modifier(CertificatePrompt(client: client))
    }
}

private struct CertificatePrompt: ViewModifier {
    let client: SecurityClient
    @State private var question: CertificateQuestion?

    func body(content: Content) -> some View {
        content
            .task {
                for await next in client.questions() { question = next }
            }
            .sheet(item: Binding(get: { question }, set: { if $0 == nil { cancel() } })) { question in
                CertificatePromptView(model: CertificatePromptModel(question: question, client: client), onCancel: cancel) {
                    // The next question may have come already; only the answered one closes.
                    if self.question?.id == question.id { self.question = nil }
                }
            }
    }

    /// Closed with nothing kept; the next question, if any, follows.
    private func cancel() {
        guard let question else { return }
        self.question = nil
        Task { try? await client.answer(question, nil) }
    }
}

#Preview("Prompt") {
    CertificatePromptView(model: CertificatePromptModel(question: Fixtures.certificateQuestion, client: .fixture()), onCancel: {})
}

#Preview("Changed") {
    var question = Fixtures.certificateQuestion
    question.changed = true
    question.previousSha256 = "CD:CD:CD"
    return CertificatePromptView(model: CertificatePromptModel(question: question, client: .fixture()), onCancel: {})
}

#Preview("Accepted") {
    NavigationStack {
        Form { CertificatesSection(account: Fixtures.account, client: .fixture()) }
    }
}
