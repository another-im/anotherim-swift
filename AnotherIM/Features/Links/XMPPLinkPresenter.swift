import SwiftfulRouting
import SwiftUI

extension View {
    /// Act on the `xmpp:` links the app is handed (`XMPPLinkInbox`), from
    /// the screen this is put on: the tabs or the welcome.
    func xmppLinks(_ scope: XMPPLinkPresenter.Scope) -> some View {
        modifier(XMPPLinkPresenter(scope: scope))
    }

    /// What `xmppLinks` asks and says, put outside its router: a chat pushed over the tabs covers their own alerts
    func xmppLinkAlerts(_ links: XMPPLinkInbox) -> some View {
        modifier(XMPPLinkAlerts(links: links))
    }
}

/// A link's question, or a word about it where there is nothing to confirm
struct XMPPLinkAlert {
    let title: String
    var message: String?
    var confirm: String?
    var onConfirm: @MainActor () -> Void = {}
}

private struct XMPPLinkAlerts: ViewModifier {
    @ObservedObject var links: XMPPLinkInbox

    func body(content: Content) -> some View {
        content.alert(
            links.alert?.title ?? "",
            isPresented: Binding(get: { links.alert != nil }, set: { if !$0 { links.alert = nil } }),
            presenting: links.alert
        ) { alert in
            if let confirm = alert.confirm {
                Button(String(localized: .globalCancel), role: .cancel) {}
                Button(confirm, action: alert.onConfirm)
            } else {
                Button(String(localized: .globalOk), role: .cancel) {}
            }
        } message: { alert in
            if let message = alert.message { Text(message) }
        }
        .overlay(alignment: .top) {
            if links.isChecking { checking }
        }
        .animation(.default, value: links.isChecking)
        // the lock took the screens the answer would open on
        .onDisappear {
            links.alert = nil
            links.stopChecking()
        }
    }

    private var checking: some View {
        HStack(spacing: SharedStyle.Space.x12) {
            ProgressView()
            Text(String(localized: "Links.checking", defaultValue: "Checking…"))
                .font(SharedStyle.Fonts.callout)
                .foregroundStyle(SharedStyle.Colors.Text.main)
        }
        .padding(SharedStyle.Space.x16)
        .materialBackground()
        .padding(SharedStyle.Space.x16)
        .transition(.move(edge: .top).combined(with: .opacity))
        .accessibilityElement(children: .combine)
    }
}

/// What the app does with an `xmpp:` link (web's `state/deep-link.ts` and
/// the shell around it): `account parse_uri` says what it asks for
/// (`XMPPLinkRoute`), and the screen it needs comes up, prefilled, for the
/// person to finish. Nothing is added, joined or sent without their tap, and an
/// address the account does not have is asked about first (`XMPPLinkQuestion`):
///
/// - an invitation opens Invite a contact on its accept half;
/// - a room opens Join a group with the room (and its password) filled in,
///   which warns about one the account does not have in place of the question;
/// - a chat opens -- a room's as a room when the chat list has it -- its
///   `body` put in the field when the field is empty; what an address the
///   account does not have is, is found out first (`openUnknown`);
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
        case join(room: String, password: String?, owner: BareJID, unknown: Bool)

        var id: String {
            switch self {
            case .invitation(let uri):
                "invitation \(uri)"

            case .join(let room, _, _, _):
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
            .sharedSheet(item: $sheet) { sheet in
                switch sheet {
                case .invitation(let uri):
                    InviteContactSheet(env: env, acceptURI: uri)
                        .environmentObject(env)

                case .join(let room, let password, let owner, let unknown):
                    JoinRoomSheet(
                        initialAddress: room, initialPassword: password, initialOwner: owner, isUnknownLink: unknown, onJoined: openRoom
                    )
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

        case .invitation(let uri, let jid):
            await follow(route, to: jid, on: pending) { _ in sheet = .invitation(uri) }

        case .join(let room, let password):
            await follow(route, to: room, on: pending) { found in
                sheet = .join(room: room, password: password, owner: found.account, unknown: !found.knows && !pending.asked)
            }

        case .chat(let jid, let body):
            await follow(route, to: jid, on: pending) { found in
                if found.knows {
                    openChat(jid, body: body, found: found)
                } else {
                    openUnknown(jid, body: body, found: found)
                }
            }

        case .contact(let jid, let name):
            await follow(route, to: jid, on: pending) { addContact(jid, name: name, owner: $0.account) }

        case .unsupported:
            showProblem(String(localized: "Links.unsupported", defaultValue: "This app cannot do what that link asks yet"))
        }
    }

    // MARK: The routes

    /// `open` at once for an address the account has, else only on yes: until then nothing goes to its server
    private func follow(
        _ route: XMPPLinkRoute,
        to jid: String,
        on pending: XMPPLinkInbox.Pending,
        open: @escaping @MainActor (XMPPLinkOwner.Found) -> Void
    ) async {
        guard let found = await linkOwner(for: try? BareJID(jid), authority: XMPPLinkRoute.authority(pending.uri)) else { return }
        guard let question = XMPPLinkQuestion(route, known: found.knows || pending.asked) else { return open(found) }
        env.links.show(XMPPLinkAlert(title: question.title, message: question.message, confirm: question.confirm) { open(found) })
    }

    private func confirmSignIn(uri: String, jid: String) {
        env.links.show(XMPPLinkAlert(
            title: String(localized: "Links.login.title", defaultValue: "Sign in on this device?"),
            message: jid.isEmpty
                ? nil
                : String(localized: "Links.login.message", defaultValue: "The link signs \(jid) in here, without its password"),
            confirm: String(localized: "DeviceLinkScan.signIn")
        ) {
            Task { @MainActor in
                do {
                    _ = try await env.loginFromUri(uri)
                    await env.askFolderSync()
                } catch {
                    showProblem(XMPPError.from(error).message)
                }
            }
        })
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
            router.showScreen(.sheet, onDismiss: { Task { await env.askFolderSync() } }, destination: { sheetRouter in
                RegistrationScreen(viewModel: registration, signIn: signIn) { _ in
                    sheetRouter.dismissScreen()
                }
                .environmentObject(env)
            })
        }
    }

    /// The chat as its row has it (a room as a room, the draft other
    /// devices published in the field) when the account's list holds it.
    private func openChat(_ jidText: String, body: String?, found: XMPPLinkOwner.Found) {
        guard let peer = try? BareJID(jidText) else { return }
        let model = ChatViewModel(appEnv: env, owner: found.account, peer: peer, entry: found.entry)
        // The link's words go in only where nothing was being written.
        if let body, model.draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            model.setDraftText(body)
        }
        router.showChat(in: chatPane, model)
    }

    /// A chat link's address the account does not have, once agreed to: its server is asked what it is
    /// (anotherim-js `identifyShown`, `goOnWith`), as a link may leave out `?join`. A room goes to its join sheet,
    /// which warns in its own words; offline nothing is known against it and the chat opens
    private func openUnknown(_ jidText: String, body: String?, found: XMPPLinkOwner.Found) {
        guard let jid = try? BareJID(jidText), let api = try? env.api() else { return }
        env.links.check {
            try await api.rosterIdentify(found.account.rawValue, address: jid.rawValue)
        } then: { id in
            switch id.map({ AddressVerdict($0, typed: jid) }) ?? .add(jid) {
            case .add:
                openChat(jidText, body: body, found: found)

            case .room(let room):
                sheet = .join(room: room.rawValue, password: nil, owner: found.account, unknown: true)

            case .refuse(let why):
                env.links.show(XMPPLinkAlert(title: why))

            case .askAnyway(let why):
                env.links.show(XMPPLinkAlert(title: why, confirm: String(localized: "Links.openAnyway", defaultValue: "Open anyway")) {
                    openChat(jidText, body: body, found: found)
                })
            }
        }
    }

    private func addContact(_ jidText: String, name: String?, owner: BareJID) {
        let model = AddContactViewModel(appEnv: env)
        model.ownerCredentials = owner
        model.contactJID = jidText
        // The link author's name for them is offered, never filled in unasked.
        model.suggestedName = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        router.showScreen(.sheet) { _ in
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
    private func linkOwner(for target: BareJID?, authority: BareJID?) async -> XMPPLinkOwner.Found? {
        let enabled = ((try? await env.accounts()) ?? []).filter(\.enabled).map(\.bareJID).sorted()
        guard !enabled.isEmpty, let runtime = try? env.xmppRuntime() else {
            showProblem(String(localized: "Links.noAccount", defaultValue: "Turn on an account to open this link"))
            return nil
        }
        return await XMPPLinkOwner.find(target, among: enabled, authority: authority, runtime: runtime)
    }

    private func showProblem(_ message: String, title: String? = nil) {
        env.links.show(XMPPLinkAlert(title: title ?? String(localized: .globalError), message: message))
    }
}
