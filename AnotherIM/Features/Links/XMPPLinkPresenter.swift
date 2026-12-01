import SwiftfulRouting
import SwiftUI

extension View {
    /// Act on the `xmpp:` links the app is handed (`XMPPLinkInbox`), from
    /// the screen this is put on: the tabs or the welcome.
    func xmppLinks(_ scope: XMPPLinkPresenter.Scope) -> some View {
        modifier(XMPPLinkPresenter(scope: scope))
    }
}

/// What the app does with an `xmpp:` link (web's `state/deep-link.ts` and
/// the shell around it): `account parse_uri` says what it asks for
/// (`XMPPLinkRoute`), and the screen it needs comes up, prefilled, for the
/// person to finish. Nothing is added, joined or sent without their tap:
///
/// - an invitation opens Invite a contact on its accept half;
/// - a room opens Join a group with the room (and its password) filled in;
/// - a chat opens -- a room's as a room when the chat list has it -- its
///   `body` put in the field when the field is empty;
/// - a contact to add opens Add contact with the address, the name the link
///   suggests offered rather than filled in (web's state/contact-name.ts);
/// - a sign-in code is asked about, then signed in with as the sign-in's QR
///   screen does (`AppEnvironment.loginFromUri`);
/// - a registration opens Create an account at that server, a XEP-0445
///   token first held for it (`account add_from_uri`), the name the link
///   names filled in.
///
/// A chat, a contact and a room are acted on from the account
/// `XMPPLinkOwner` picks. On the welcome only a sign-in code and a
/// registration can be done; any other link waits in the inbox for the
/// sign-in, said once. A link the backend could not be asked about waits
/// too, and is asked about again when an account connects.
struct XMPPLinkPresenter: ViewModifier {
    enum Scope {
        case welcome
        case main
    }

    let scope: Scope

    @EnvironmentObject private var env: AppEnvironment
    @Environment(\.router) private var router
    @Environment(\.chatPane) private var chatPane
    @State private var sheet: LinkSheet?
    @State private var working = false

    enum LinkSheet: Identifiable {
        case invitation(String)
        case join(room: String, password: String?, owner: BareJID?)

        var id: String {
            switch self {
            case .invitation(let uri):
                "invitation \(uri)"

            case .join(let room, _, _):
                "join \(room)"
            }
        }
    }

    func body(content: Content) -> some View {
        content
            .onReceive(env.links.$pending) { pending in
                guard pending != nil else { return }
                // `$pending` speaks before the inbox holds the link: it is read on the next turn
                Task { @MainActor in handleNext() }
            }
            .task {
                // A link kept because the backend did not answer is asked
                // about again once an account is up.
                guard let runtime = try? env.xmppRuntime() else { return }
                let ready = await runtime.events { event in
                    if case .connectionState(.ready) = event.kind { return true }
                    return false
                }
                for await _ in ready where env.links.pending != nil {
                    handleNext()
                }
            }
            .sheet(item: $sheet) { sheet in
                switch sheet {
                case .invitation(let uri):
                    InviteContactSheet(env: env, acceptURI: uri)
                        .environmentObject(env)

                case .join(let room, let password, let owner):
                    JoinRoomSheet(initialAddress: room, initialPassword: password, initialOwner: owner, onJoined: openRoom)
                        .environmentObject(env)
                }
            }
    }

    /// One link at a time: a link that came while another was being read is
    /// looked at once that one is done.
    private func handleNext() {
        guard !working, let pending = env.links.pending, let api = try? env.api() else { return }
        working = true
        Task { @MainActor in
            do {
                let route = try await XMPPLinkRoute.resolve(pending.uri) { try await api.accountParseUri($0) }
                await act(route, on: pending)
            } catch {
                // Not read (the backend starting or gone, no answer): kept,
                // said once, and asked about again at the next connect.
                if !pending.quiet {
                    env.links.hush(pending.id)
                    showProblem(XMPPError.from(error).message)
                }
                working = false
                return
            }
            working = false
            if let next = env.links.pending, next.id != pending.id {
                handleNext()
            }
        }
    }

    private func act(_ route: XMPPLinkRoute?, on pending: XMPPLinkInbox.Pending) async {
        guard let route else {
            env.links.take(pending.id)
            showProblem(String(localized: "Links.notALink", defaultValue: "That is not a link this app can open"))
            return
        }
        if scope == .welcome, !route.actsWithoutAccount {
            // Kept for the tabs, which take it once an account is signed in.
            if !pending.quiet {
                env.links.hush(pending.id)
                showProblem(
                    String(localized: "Links.signInFirst", defaultValue: "Sign in first: the link opens once you are signed in"),
                    title: String(localized: "Links.signInFirst.title", defaultValue: "Not signed in")
                )
            }
            return
        }
        env.links.take(pending.id)

        switch route {
        case .login(let uri, let jid):
            confirmSignIn(uri: uri, jid: jid)

        case .register(let domain, let username, let uri, let invitation):
            await openRegistration(domain: domain, username: username, uri: uri, invitation: invitation)

        case .invitation(let uri):
            sheet = .invitation(uri)

        case .join(let room, let password, let uri):
            guard let found = await linkOwner(for: try? BareJID(room), authority: XMPPLinkRoute.authority(uri)) else { return }
            sheet = .join(room: room, password: password, owner: found.account)

        case .chat(let jid, let body):
            await openChat(jid, body: body, authority: XMPPLinkRoute.authority(pending.uri))

        case .contact(let jid, let name):
            await addContact(jid, name: name, authority: XMPPLinkRoute.authority(pending.uri))

        case .unsupported:
            showProblem(String(localized: "Links.unsupported", defaultValue: "This app cannot do what that link asks yet"))
        }
    }

    // MARK: The routes

    private func confirmSignIn(uri: String, jid: String) {
        router.showAlert(
            .alert,
            title: String(localized: "Links.login.title", defaultValue: "Sign in on this device?"),
            subtitle: jid.isEmpty
                ? nil
                : String(localized: "Links.login.message", defaultValue: "The link signs \(jid) in here, without its password")
        ) {
            Button(String(localized: .globalCancel), role: .cancel) {}
            Button(String(localized: "DeviceLinkScan.signIn")) {
                Task { @MainActor in
                    do {
                        _ = try await env.loginFromUri(uri)
                    } catch {
                        showProblem(XMPPError.from(error).message)
                    }
                }
            }
        }
    }

    /// Create an account at the link's server; an invitation's token is
    /// held for it first, and libtacky presents it (with the name the link
    /// names filled in) at the registration that follows. Without a token
    /// the name the link names is put in the form's username here.
    private func openRegistration(domain: String, username: String, uri: String, invitation: Bool) async {
        if invitation {
            do {
                _ = try await env.api().accountAddFromUri(uri)
            } catch {
                showProblem(XMPPError.from(error).message)
                return
            }
        }
        let context: SignInContext = scope == .welcome ? .welcome : .addAccount
        let signIn = SignInModel(env: env, context: context, backup: false)
        if domain != SignInMethods.defaultServer {
            signIn.otherServer = true
            signIn.serverText = domain
        }
        let registration = RegistrationViewModel(appEnv: env)
        if !invitation, !username.isEmpty {
            // Over what the server's form fills in, as a value typed before a retry is.
            registration.values["username"] = [username]
        }
        switch scope {
        case .welcome:
            router.showScreen(.push) { _ in
                RegistrationScreen(viewModel: registration, signIn: signIn)
            }

        case .main:
            router.showScreen(.sheet) { sheetRouter in
                RegistrationScreen(viewModel: registration, signIn: signIn) { _ in
                    sheetRouter.dismissScreen()
                }
                .environmentObject(env)
            }
        }
    }

    /// The chat as its row has it (a room as a room, the draft other
    /// devices published in the field) when the account's list holds it.
    private func openChat(_ jidText: String, body: String?, authority: BareJID?) async {
        guard let peer = try? BareJID(jidText), let found = await linkOwner(for: peer, authority: authority) else { return }
        let model = ChatViewModel(appEnv: env, owner: found.account, peer: peer, entry: found.entry)
        // The link's words go in only where nothing was being written.
        if let body, model.draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            model.setDraftText(body)
        }
        router.showChat(in: chatPane, model)
    }

    private func addContact(_ jidText: String, name: String?, authority: BareJID?) async {
        guard let found = await linkOwner(for: try? BareJID(jidText), authority: authority) else { return }
        let model = AddContactViewModel(appEnv: env)
        model.ownerCredentials = found.account
        model.contactJID = jidText
        // The link author's name for them is offered, never filled in unasked.
        model.suggestedName = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        router.showScreen(.fullScreenCover) { _ in
            AddContactScreen(viewModel: model) { owner in
                openChat(owner: owner, peer: owner)
            }
        }
    }

    private func openRoom(owner: BareJID, room: BareJID) {
        router.showChat(in: chatPane, ChatViewModel(appEnv: env, owner: owner, peer: room, isRoom: true))
    }

    private func openChat(owner: BareJID, peer: BareJID) {
        router.showChat(in: chatPane, ChatViewModel(appEnv: env, owner: owner, peer: peer))
    }

    /// The account a link acts from (`XMPPLinkOwner`), and the chat row it
    /// has for `target`: the link's authority when it names an enabled
    /// account, else one whose chat list or roster holds the address.
    private func linkOwner(for target: BareJID?, authority: BareJID?) async -> (account: BareJID, entry: ChatEntry?)? {
        let enabled = ((try? await env.accounts()) ?? []).filter(\.enabled).map(\.bareJID).sorted()
        guard !enabled.isEmpty, let runtime = try? env.xmppRuntime() else {
            showProblem(String(localized: "Links.noAccount", defaultValue: "Turn on an account to open this link"))
            return nil
        }
        // Named by the link: only its own list is read.
        let asked = authority.flatMap { enabled.contains($0) ? [$0] : nil } ?? enabled
        var candidates: [XMPPLinkOwner.Candidate] = []
        var entries: [BareJID: ChatEntry] = [:]
        for account in asked {
            var knows = false
            if let target {
                let rows = (try? await runtime.api.chatList(account.rawValue)) ?? []
                if let row = rows.first(where: { RoomAddress.sameChat($0.jid, target.rawValue) }) {
                    entries[account] = row
                    knows = true
                } else if let roster = try? await runtime.api.rosterGet(account.rawValue) {
                    knows = roster.contains { (try? BareJID($0.jid)) == target }
                }
            }
            let connected = await runtime.state(for: account).permitsOnlineActions
            candidates.append(XMPPLinkOwner.Candidate(account: account, connected: connected, knows: knows))
        }
        guard let account = XMPPLinkOwner.pick(candidates, authority: authority) else { return nil }
        return (account, entries[account])
    }

    private func showProblem(_ message: String, title: String? = nil) {
        router.showAlert(.alert, title: title ?? String(localized: .globalError), subtitle: message) {
            Button(String(localized: .globalOk), role: .cancel) {}
        }
    }
}
