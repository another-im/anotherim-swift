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
    case invitation(uri: String)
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
                return .invitation(uri: uri)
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

    /// Ask the backend what the link is; a link it does not read may still
    /// be a plain address (`withoutQuery`), and anything else is `nil`.
    static func resolve(
        _ uri: String,
        parse: @Sendable (String) async throws -> TackyTypes.XmppLink
    ) async -> XMPPLinkRoute? {
        let text = uri.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.lowercased().hasPrefix("xmpp:") else { return nil }
        if let link = try? await parse(text) {
            return make(link, uri: text)
        }
        return withoutQuery(text)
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
    }

    @Published private(set) var pending: Pending?

    /// A URL the system opened the app with; anything but `xmpp:` is not ours.
    func receive(_ url: URL) {
        receive(text: url.absoluteString)
    }

    /// Hold `text` when it is an `xmpp:` link; answers whether it was one.
    @discardableResult
    func receive(text: String, quiet: Bool = false) -> Bool {
        let uri = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard uri.lowercased().hasPrefix("xmpp:") else { return false }
        pending = Pending(id: UUID(), uri: uri, quiet: quiet)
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
