import SwiftUI
import UIKit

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
            error = String(localized: "Invite.noAccount", defaultValue: "Turn on an account to invite someone")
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
                    error = String(localized: "Invite.noAccount", defaultValue: "Turn on an account to invite someone")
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
                defaultValue: "That is not a sign-in code or an invitation link"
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
