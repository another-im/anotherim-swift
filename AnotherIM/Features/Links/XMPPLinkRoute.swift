import Foundation

/// What an `xmpp:` link handed to the app asks for, by XEP-0147 query type:
/// web's `state/deep-link.ts` `classify`, read from libtacky's `account
/// parse_uri` rather than parsed here, so the app and the backend agree on
/// what a link is (percent-decoding, a token's shape, a path that names no
/// address).
///
/// - `login`: this app's device sign-in code, for `account add_from_uri`;
/// - `invitation`: a XEP-0379 contact invitation (`?roster;preauth=`), for
///   `roster accept_invite`;
/// - `join`: `?join`, a room, with its `password` when the link has one;
/// - `chat`: `?message` or no query at all, a chat to open, its `body` put in
///   the field when the field is empty;
/// - `contact`: `?roster` or `?subscribe` without a token, a contact to add,
///   with the `name` the link suggests;
/// - `register`: `?register`, an account to create at the link's server,
///   with a XEP-0445 token when it carries one;
/// - `unsupported`: the other query types of the registry (`invite`, `vcard`,
///   `command`, ...), which libtacky reads and this app does not act on yet.
enum XMPPLinkRoute: Equatable, Sendable {
    case login(uri: String, jid: String)
    case invitation(uri: String, jid: String)
    case join(room: String, password: String?, uri: String)
    case chat(jid: String, body: String?)
    case contact(jid: String, name: String?)
    case register(domain: String, username: String, uri: String, invitation: Bool)
    case unsupported(action: String)

    /// The route for what `account parse_uri` answered about `uri`.
    static func make(_ link: TackyTypes.XmppLink, uri: String) -> XMPPLinkRoute {
        let bare = bareAddress(link.jid)
        switch link.action {
        case "login":
            return .login(uri: uri, jid: bare)

        case "roster":
            // A token makes it an invitation; without one it is only an
            // address to add, as XEP-0147's `roster` always was.
            if !link.preauth.isEmpty {
                return .invitation(uri: uri, jid: bare)
            }
            return .contact(jid: bare, name: nonEmpty(link.name))

        case "subscribe":
            return .contact(jid: bare, name: nil)

        case "join":
            return .join(room: bare, password: nonEmpty(link.params["password"]), uri: uri)

        case "message":
            return .chat(jid: bare, body: nonEmpty(link.params["body"]))

        case "register":
            return .register(domain: link.domain, username: link.username, uri: uri, invitation: !link.preauth.isEmpty)

        default:
            return .unsupported(action: link.action)
        }
    }

    /// `xmpp:juliet@example.org`, a link with no query: a chat to open.
    /// libtacky refuses it (its query type is none of the registry's), so
    /// it is read here, after the backend said no. `xmpp://authority/path`
    /// names the account to act from before the target, as XEP-0147 2.3
    /// has it; the target is the path.
    static func withoutQuery(_ uri: String) -> XMPPLinkRoute? {
        var rest = Substring(uri.trimmingCharacters(in: .whitespacesAndNewlines))
        guard rest.lowercased().hasPrefix("xmpp:") else { return nil }
        rest = rest.dropFirst(5)
        if rest.hasPrefix("//") {
            let afterAuthority = rest.dropFirst(2)
            guard let slash = afterAuthority.firstIndex(of: "/") else { return nil }
            rest = afterAuthority[afterAuthority.index(after: slash)...]
        }
        if let hash = rest.firstIndex(of: "#") {
            rest = rest[..<hash]
        }
        guard !rest.contains("?"), let decoded = String(rest).removingPercentEncoding else { return nil }
        guard let jid = try? BareJID(bareAddress(decoded)) else { return nil }
        return .chat(jid: jid.rawValue, body: nil)
    }

    /// Ask the backend what the link is; a link it refuses may still be a
    /// plain address (`withoutQuery`), and anything else is `nil`. A
    /// question that got no answer (the backend starting or gone, a
    /// timeout) is thrown: the link is kept, not called no link.
    static func resolve(
        _ uri: String,
        parse: @Sendable (String) async throws -> TackyTypes.XmppLink
    ) async throws -> XMPPLinkRoute? {
        let text = uri.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.lowercased().hasPrefix("xmpp:") else { return nil }
        do {
            return make(try await parse(text), uri: text)
        } catch TackyError.backend(_) {
            return withoutQuery(text)
        }
    }

    /// The account `xmpp://account@host/target` names to act from (XEP-0147
    /// 2.3), bare; `nil` for a link with no authority or one naming no address.
    static func authority(_ uri: String) -> BareJID? {
        var rest = Substring(uri.trimmingCharacters(in: .whitespacesAndNewlines))
        guard rest.lowercased().hasPrefix("xmpp://") else { return nil }
        rest = rest.dropFirst(7)
        let end = rest.firstIndex { $0 == "/" || $0 == "?" || $0 == "#" } ?? rest.endIndex
        guard let decoded = String(rest[..<end]).removingPercentEncoding else { return nil }
        return try? BareJID(bareAddress(decoded))
    }

    /// Whether a screen of the welcome, before any account is signed in,
    /// can act on the link: a sign-in code and a registration can, the rest
    /// need an account and wait for one.
    var actsWithoutAccount: Bool {
        switch self {
        case .login, .register:
            true

        default:
            false
        }
    }

    private static func bareAddress(_ jid: String) -> String {
        guard let slash = jid.firstIndex(of: "/") else { return jid }
        return String(jid[..<slash])
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : value
    }
}

// MARK: - The question

/// What is asked before a link's address hears from us, as whoever made the link would learn who followed it
/// (anotherim-js `#askChatLink` and `#askDeepLink`); none for an address already among the chats or the contacts.
/// A room's is said by the join sheet itself (`JoinRoomSheet.isUnknownLink`).
/// The message names the server whole: the system cuts a long title, and the server is at its end
struct XMPPLinkQuestion: Equatable {
    let title: String
    let message: String
    let confirm: String

    init?(_ route: XMPPLinkRoute, known: Bool) {
        guard !known else { return nil }
        switch route {
        case .chat(let jid, _):
            let server = (try? BareJID(jid))?.domain ?? jid
            title = String(localized: "Links.ask.chat", defaultValue: "Open a chat with \(jid)?")
            message = String(localized: "Links.ask.chat.message", defaultValue: "\(server) will see your address")
            confirm = String(localized: "ContactInfo.tile.openChat")

        case .contact(let jid, _), .invitation(_, let jid):
            title = String(localized: "Links.ask.contact", defaultValue: "Add \(jid) as a contact?")
            message = jid + "\n" + String(
                localized: "Links.ask.contact.message",
                defaultValue: "They get your address and, once accepted, see when you are online. Continue only if you know them"
            )
            confirm = String(localized: "Chat.card.contact.add", defaultValue: "Add contact")

        case .join, .login, .register, .unsupported:
            return nil
        }
    }
}

// MARK: - The account

/// The account a link acts from (web's `Store.#accountOf`, which opens a
/// chat on the account whose list holds it, and the shell, which follows a
/// link only with a connected account): the one the link's authority names
/// when it is enabled; else one that knows the address (in its chat list or
/// roster), connected first; else the first connected; else the first
/// enabled. Ties go alphabetically, as the sheets' account pickers list them.
enum XMPPLinkOwner {
    struct Candidate: Equatable {
        let account: BareJID
        let connected: Bool
        /// The address is in the account's chat list or roster.
        let knows: Bool
    }

    static func pick(_ candidates: [Candidate], authority: BareJID?) -> BareJID? {
        if let authority, candidates.contains(where: { $0.account == authority }) {
            return authority
        }
        let ranked = candidates.sorted { lhs, rhs in
            if lhs.knows != rhs.knows { return lhs.knows }
            if lhs.connected != rhs.connected { return lhs.connected }
            return lhs.account < rhs.account
        }
        return ranked.first?.account
    }

    struct Found {
        let account: BareJID
        /// the chat's row, where the account's list has it
        let entry: ChatEntry?
        /// the address is among the account's chats or contacts
        let knows: Bool
    }

    /// The account of `enabled` a link to `target` acts from, by what the backend keeps here: nothing is sent
    /// to anyone.
    static func find(_ target: BareJID?, among enabled: [BareJID], authority: BareJID?, runtime: XMPPRuntime) async -> Found? {
        // Named by the link: only its own list is read.
        let asked = authority.flatMap { enabled.contains($0) ? [$0] : nil } ?? enabled
        var candidates: [Candidate] = []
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
            candidates.append(Candidate(account: account, connected: connected, knows: knows))
        }
        guard let account = pick(candidates, authority: authority) else { return nil }
        return Found(account: account, entry: entries[account], knows: candidates.contains { $0.account == account && $0.knows })
    }
}

// MARK: - The inbox

/// The `xmpp:` links handed to the app (`onOpenURL`: a link tapped in
/// another app, a QR code read by the Camera), held until a screen that can
/// act on them is up: the tabs for everything, the welcome for a sign-in code
/// or a registration (`XMPPLinkPresenter`). A link that came while the store
/// was locked waits for the unlock; one that needs an account waits for the
/// sign-in. Only the newest is kept: a second link is the person changing
/// their mind.
@MainActor
final class XMPPLinkInbox: ObservableObject {
    struct Pending: Identifiable, Equatable, Sendable {
        let id: UUID
        let uri: String
        /// Already explained (or handed in by a screen that explained it
        /// itself): a screen that cannot act on it keeps it without a word.
        var quiet: Bool
        /// joining was asked about by the screen that handed it in
        let asked: Bool
    }

    @Published private(set) var pending: Pending?
    /// what is asked or said about a link now (`xmppLinkAlerts`)
    @Published var alert: XMPPLinkAlert?
    /// an address is being asked about, for longer than `noticeAfter`: a quick answer shows nothing
    @Published private(set) var isChecking = false
    private var checking: Task<Void, Never>?

    /// anotherim-js `toastWhile`
    static let noticeAfter: Duration = .milliseconds(300)

    /// One at a time: another while one is up is dropped, never put under the words of the first
    func show(_ alert: XMPPLinkAlert) {
        guard self.alert == nil else { return }
        self.alert = alert
    }

    /// `then` with what `identify` answers, nil when it could not be asked; the newest link's only
    func check(
        _ identify: @escaping @Sendable () async throws -> TackyTypes.AddressIdentity,
        then: @escaping @MainActor (TackyTypes.AddressIdentity?) -> Void
    ) {
        stopChecking()
        checking = Task {
            let notice = Task {
                try? await Task.sleep(for: Self.noticeAfter)
                if !Task.isCancelled { isChecking = true }
            }
            let id = try? await identify()
            notice.cancel()
            guard !Task.isCancelled else { return }
            isChecking = false
            then(id)
        }
    }

    func stopChecking() {
        checking?.cancel()
        isChecking = false
    }

    /// A URL the system opened the app with; anything but `xmpp:` is not ours.
    func receive(_ url: URL) {
        receive(text: url.absoluteString)
    }

    /// Hold `text` when it is an `xmpp:` link; answers whether it was one.
    @discardableResult
    func receive(text: String, quiet: Bool = false, asked: Bool = false) -> Bool {
        let uri = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard uri.lowercased().hasPrefix("xmpp:") else { return false }
        pending = Pending(id: UUID(), uri: uri, quiet: quiet, asked: asked)
        return true
    }

    /// The link is being acted on: it leaves the inbox, unless a newer one
    /// came meanwhile.
    func take(_ id: UUID) {
        if pending?.id == id {
            pending = nil
        }
    }

    /// The link stays, explained once.
    func hush(_ id: UUID) {
        if pending?.id == id {
            pending?.quiet = true
        }
    }
}
