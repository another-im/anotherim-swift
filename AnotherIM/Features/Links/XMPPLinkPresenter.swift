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
/// - a room opens Join a group with the link (and its password) filled in;
/// - a chat opens, its `body` put in the field when the field is empty;
/// - a contact to add opens Add contact with the address and name;
/// - a sign-in code is asked about, then signed in with as the sign-in's QR
///   screen does (`AppEnvironment.loginFromUri`);
/// - a registration opens Create an account at that server, a XEP-0445
///   token first held for it (`account add_from_uri`).
///
/// On the welcome only the last two can be done; any other link waits in
/// the inbox for the sign-in, said once.
struct XMPPLinkPresenter: ViewModifier {
    enum Scope {
        case welcome
        case main
    }

    let scope: Scope

    @EnvironmentObject private var env: AppEnvironment
    @Environment(\.router) private var router
    @State private var sheet: LinkSheet?
    @State private var working = false

    enum LinkSheet: Identifiable {
        case invitation(String)
        case join(String)

        var id: String {
            switch self {
            case .invitation(let uri):
                "invitation \(uri)"

            case .join(let uri):
                "join \(uri)"
            }
        }
    }

    func body(content: Content) -> some View {
        content
            .onReceive(env.links.$pending) { pending in
                guard pending != nil else { return }
                handleNext()
            }
            .sheet(item: $sheet) { sheet in
                switch sheet {
                case .invitation(let uri):
                    InviteContactSheet(env: env, acceptURI: uri)
                        .environmentObject(env)

                case .join(let uri):
                    JoinRoomSheet(initialAddress: uri, onJoined: openRoom)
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
            let route = await XMPPLinkRoute.resolve(pending.uri) { try await api.accountParseUri($0) }
            await act(route, on: pending)
            working = false
            if let next = env.links.pending, next.id != pending.id {
                handleNext()
            }
        }
    }

    private func act(_ route: XMPPLinkRoute?, on pending: XMPPLinkInbox.Pending) async {
        guard let route else {
            env.links.take(pending.id)
            showProblem(String(localized: "Links.notALink", defaultValue: "That is not a link this app can open."))
            return
        }
        if scope == .welcome, !route.actsWithoutAccount {
            // Kept for the tabs, which take it once an account is signed in.
            if !pending.quiet {
                env.links.hush(pending.id)
                showProblem(
                    String(localized: "Links.signInFirst", defaultValue: "Sign in first: the link opens once you are signed in."),
                    title: String(localized: "Links.signInFirst.title", defaultValue: "Not signed in")
                )
            }
            return
        }
        env.links.take(pending.id)

        switch route {
        case .login(let uri, let jid):
            confirmSignIn(uri: uri, jid: jid)

        case .register(let domain, _, let uri, let invitation):
            await openRegistration(domain: domain, uri: uri, invitation: invitation)

        case .invitation(let uri):
            sheet = .invitation(uri)

        case .join(_, _, let uri):
            sheet = .join(uri)

        case .chat(let jid, let body):
            await openChat(jid, body: body)

        case .contact(let jid, let name):
            await addContact(jid, name: name)

        case .unsupported:
            showProblem(String(localized: "Links.unsupported", defaultValue: "This app cannot do what that link asks yet."))
        }
    }

    // MARK: The routes

    private func confirmSignIn(uri: String, jid: String) {
        router.showAlert(
            .alert,
            title: String(localized: "Links.login.title", defaultValue: "Sign in on this device?"),
            subtitle: jid.isEmpty
                ? nil
                : String(localized: "Links.login.message", defaultValue: "The link signs \(jid) in here, without its password.")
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
    /// names filled in) at the registration that follows.
    private func openRegistration(domain: String, uri: String, invitation: Bool) async {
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

    private func openChat(_ jidText: String, body: String?) async {
        guard let owner = await firstAccount(), let peer = try? BareJID(jidText) else { return }
        let model = ChatViewModel(appEnv: env, owner: owner, peer: peer)
        // The link's words go in only where nothing was being written.
        if let body, model.draftText.isEmpty {
            model.setDraftText(body)
        }
        router.showScreen(.push) { _ in
            ChatScreen(viewModel: model)
        }
    }

    private func addContact(_ jidText: String, name: String?) async {
        guard let owner = await firstAccount() else { return }
        let model = AddContactViewModel(appEnv: env)
        model.ownerCredentials = owner
        model.contactJID = jidText
        model.contactName = name ?? ""
        router.showScreen(.fullScreenCover) { _ in
            AddContactScreen(viewModel: model) { owner in
                openChat(owner: owner, peer: owner)
            }
        }
    }

    private func openRoom(owner: BareJID, room: BareJID) {
        router.showScreen(.push) { _ in
            ChatScreen(viewModel: ChatViewModel(appEnv: env, owner: owner, peer: room, isRoom: true))
        }
    }

    private func openChat(owner: BareJID, peer: BareJID) {
        router.showScreen(.push) { _ in
            ChatScreen(viewModel: ChatViewModel(appEnv: env, owner: owner, peer: peer))
        }
    }

    /// The account a link acts from: the first enabled one, as the sheets
    /// that have an account picker start with.
    private func firstAccount() async -> BareJID? {
        let records = (try? await env.accounts()) ?? []
        if let first = records.filter(\.enabled).map(\.bareJID).min() {
            return first
        }
        showProblem(String(localized: "Links.noAccount", defaultValue: "Turn on an account to open this link."))
        return nil
    }

    private func showProblem(_ message: String, title: String? = nil) {
        router.showAlert(.alert, title: title ?? String(localized: .globalError), subtitle: message) {
            Button(String(localized: .globalOk), role: .cancel) {}
        }
    }
}
