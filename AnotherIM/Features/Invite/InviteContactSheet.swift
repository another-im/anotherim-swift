import SwiftUI
import UIKit

/// "Invite a contact" (web's `views/invite-sheet.ts`): a single-use XEP-0379
/// link from `roster invite`, drawn as a QR code to show in person, with Copy
/// link, New code and the share sheet; below it the place to paste one
/// received, accepted with `roster accept_invite`.
///
/// Opened with `acceptURI` it is an invitation that came from outside (an
/// `xmpp:` link handed to the app, `XMPPLinkPresenter`), and starts on the
/// accept half with it filled in rather than minting a code of its own, as
/// web's sheet does with its `uri`.
struct InviteContactSheet: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model: InviteCodeModel
    @FocusState private var pasteFocused: Bool

    init(env: AppEnvironment, acceptURI: String? = nil) {
        _model = StateObject(wrappedValue: InviteCodeModel(env: env, acceptURI: acceptURI))
    }

    var body: some View {
        NavigationStack {
            Form {
                if model.accounts.count > 1 {
                    Section {
                        Picker(
                            String(localized: "Invite.account", defaultValue: "Account"),
                            selection: Binding(get: { model.account }, set: { model.choose($0) })
                        ) {
                            ForEach(model.accounts, id: \.self) { account in
                                Text(account.rawValue).tag(Optional(account))
                            }
                        }
                    }
                }
                codeSection
                acceptSection
            }
            .navigationTitle(String(localized: "Invite.title", defaultValue: "Invite a contact"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "Invite.close", defaultValue: "Close")) { dismiss() }
                }
            }
        }
        .task {
            await model.start()
        }
        .onChange(of: model.handedOff) { _, handedOff in
            // A sign-in code pasted here goes to the link inbox, which asks
            // about it once this sheet is gone.
            if handedOff { dismiss() }
        }
    }

    // MARK: The code

    private var codeSection: some View {
        SharedSection {
            VStack(spacing: SharedStyle.Spacing.default) {
                qrCode
                if !model.uri.isEmpty {
                    Text(model.uri)
                        .font(SharedStyle.Fonts.caption2.monospaced())
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                        .multilineTextAlignment(.center)
                        .textSelection(.enabled)
                        .lineLimit(4)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityLabel(String(localized: "Invite.link", defaultValue: "Invitation link"))
                }
                HStack {
                    Button {
                        model.copy()
                    } label: {
                        Label(
                            model.copied
                                ? String(localized: "Invite.copied", defaultValue: "Link copied")
                                : String(localized: "Invite.copy", defaultValue: "Copy link"),
                            systemImage: model.copied ? "checkmark" : "doc.on.doc"
                        )
                    }
                    .disabled(model.uri.isEmpty)
                    Spacer()
                    if let url = URL(string: model.uri), !model.uri.isEmpty {
                        ShareLink(item: url) {
                            Label(String(localized: "Invite.share", defaultValue: "Share"), systemImage: "square.and.arrow.up")
                                .labelStyle(.iconOnly)
                        }
                        Spacer()
                    }
                    Button(String(localized: "Invite.new", defaultValue: "New code")) {
                        model.create()
                    }
                    .disabled(model.busy || model.account == nil)
                }
                .buttonStyle(.borderless)
                .font(SharedStyle.Fonts.callout.weight(.semibold))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, SharedStyle.Padding.small)
        } footer: {
            Text(String(
                localized: "Invite.subtitle",
                defaultValue: "Let them scan this, or send them the link. It works once."
            ))
        }
    }

    @ViewBuilder private var qrCode: some View {
        ZStack {
            RoundedRectangle(cornerRadius: SharedStyle.CornerRadius.default)
                .fill(Color.white)
            if let image = model.qrImage {
                Image(uiImage: image)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                    .padding(SharedStyle.Padding.small)
                    .accessibilityLabel(String(localized: "Invite.qr.accessibility", defaultValue: "Invitation code"))
            } else if model.busy, model.pasted.isEmpty {
                VStack(spacing: SharedStyle.Spacing.small) {
                    ProgressView()
                    Text(String(localized: "Invite.making", defaultValue: "Making a code…"))
                        .font(SharedStyle.Fonts.caption)
                        .foregroundStyle(Color(white: 0.33))
                }
            } else {
                Image(systemName: "qrcode")
                    .font(.system(size: 44, weight: .light))
                    .foregroundStyle(Color(white: 0.75))
            }
        }
        .frame(width: 220, height: 220)
    }

    // MARK: Accepting one

    private var acceptSection: some View {
        SharedSection {
            HStack {
                TextField(text: $model.pasted, prompt: Text(verbatim: "xmpp:…?roster;preauth=…")) {
                    Text(String(localized: "Invite.received", defaultValue: "Received an invitation?"))
                }
                .textContentType(.URL)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.go)
                .focused($pasteFocused)
                .onSubmit(model.accept)
                Button(String(localized: "Invite.accept", defaultValue: "Accept"), action: model.accept)
                    .buttonStyle(.borderless)
                    .fontWeight(.semibold)
                    .disabled(model.busy || model.pasted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        } header: {
            Text(String(localized: "Invite.received", defaultValue: "Received an invitation?"))
        } footer: {
            if !model.accepted.isEmpty {
                Text(String(localized: "Invite.accepted", defaultValue: "Contact request sent to \(model.accepted)."))
                    .foregroundStyle(SharedStyle.Colors.Status.green)
            } else if !model.error.isEmpty {
                Text(model.error)
                    .foregroundStyle(SharedStyle.Colors.Status.red)
            }
        }
    }
}

// MARK: - The model

/// One invitation sheet's worth of state: web's `state/invite.ts`
/// (`InviteCode`). `roster invite` mints a single-use token and answers with
/// the whole `xmpp:me@domain?roster;preauth=TOKEN` link; whoever follows it
/// is approved and asked back by libtacky without a question. `roster
/// accept_invite` is the other side: it adds the inviter, sends the
/// subscription with the token, and answers with the JID it went to. Both
/// are requests, one at a time; an answer to a code nobody wants any more
/// (the account changed, a newer code was asked for) is dropped.
@MainActor
final class InviteCodeModel: ObservableObject {
    @Published private(set) var accounts: [BareJID] = []
    @Published private(set) var account: BareJID?
    /// The `xmpp:` URI of the code on show, or "" before one is made.
    @Published private(set) var uri = ""
    @Published private(set) var qrImage: UIImage?
    /// The JID a pasted invitation sent its request to.
    @Published private(set) var accepted = ""
    @Published private(set) var busy = false
    @Published private(set) var error = ""
    @Published private(set) var copied = false
    /// A sign-in code was pasted and handed to the link inbox.
    @Published private(set) var handedOff = false
    @Published var pasted = "" {
        didSet {
            guard pasted != oldValue else { return }
            error = ""
            accepted = ""
        }
    }

    private let env: AppEnvironment
    private let startsOnAccept: Bool
    /// `start` has read the accounts; an Accept tapped before waits for it.
    private var loaded = false
    private var acceptsWhenLoaded = false
    private var generation: UInt64 = 0
    private var task: Task<Void, Never>?

    /// How long a pasted sign-in code waits for this sheet to go before the
    /// link inbox hears of it: the question it raises is put up by the
    /// screen under the sheet.
    static let handOffDelay: Duration = .milliseconds(600)

    init(env: AppEnvironment, acceptURI: String? = nil, account: BareJID? = nil) {
        self.env = env
        let uri = acceptURI?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        startsOnAccept = !uri.isEmpty
        pasted = uri
        self.account = account
        if let account {
            accounts = [account]
        }
    }

    deinit {
        task?.cancel()
    }

    /// The accounts to invite from, and the first code unless the sheet came
    /// with an invitation to accept.
    func start() async {
        if account == nil {
            let records = (try? await env.accounts()) ?? []
            accounts = records.filter(\.enabled).map(\.bareJID).sorted()
            account = accounts.first
        }
        loaded = true
        if acceptsWhenLoaded {
            acceptsWhenLoaded = false
            accept()
        }
        guard account != nil else {
            error = String(localized: "Invite.noAccount", defaultValue: "Turn on an account to invite someone.")
            return
        }
        if !startsOnAccept, uri.isEmpty {
            create()
        }
    }

    /// Another account: its own code, the old one dropped.
    func choose(_ account: BareJID?) {
        guard let account, account != self.account else { return }
        self.account = account
        generation &+= 1
        task?.cancel()
        busy = false
        uri = ""
        qrImage = nil
        accepted = ""
        error = ""
        create()
    }

    func create() {
        guard !busy, let account else { return }
        uri = ""
        qrImage = nil
        copied = false
        run { api in
            try await api.rosterInvite(account.rawValue)
        } done: { [weak self] value in
            self?.uri = value
            self?.qrImage = QRCodeImage.make(value)
        }
    }

    /// The field's text: an invitation is accepted here; a sign-in code goes
    /// to the link inbox, which asks before signing in with it (the field
    /// takes what the sign-in's QR screen takes); anything else is said to
    /// be neither.
    func accept() {
        let text = pasted.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !busy else { return }
        switch DeviceLinkURI.classify(text) {
        case .invitation:
            guard let account else {
                // Tapped before the accounts were read: done once they are.
                if loaded {
                    error = String(localized: "Invite.noAccount", defaultValue: "Turn on an account to invite someone.")
                } else {
                    acceptsWhenLoaded = true
                }
                return
            }
            accepted = ""
            run { api in
                try await api.rosterAcceptInvite(account.rawValue, uri: text)
            } done: { [weak self] jid in
                // The field emptied first: an edit of it clears the line.
                self?.pasted = ""
                self?.accepted = jid
            }

        case .login:
            handedOff = true
            let links = env.links
            Task { @MainActor in
                try? await Task.sleep(for: Self.handOffDelay)
                links.receive(text: text)
            }

        case .other:
            error = String(
                localized: "Invite.notAnInvitation",
                defaultValue: "That is not a sign-in code or an invitation link."
            )
        }
    }

    func copy() {
        guard !uri.isEmpty else { return }
        UIPasteboard.general.setPrivateString(uri)
        copied = true
    }

    private func run(
        _ request: @escaping @MainActor (TackyAPI) async throws -> String,
        done: @escaping @MainActor (String) -> Void
    ) {
        guard let api = try? env.api() else {
            error = XMPPError.notRunning.message
            return
        }
        generation &+= 1
        let thisRun = generation
        busy = true
        error = ""
        task = Task { @MainActor [weak self] in
            do {
                let value = try await request(api)
                guard let self, self.generation == thisRun else { return }
                self.busy = false
                done(value)
            } catch {
                guard let self, self.generation == thisRun else { return }
                self.busy = false
                self.error = XMPPError.from(error).message
            }
        }
    }
}
