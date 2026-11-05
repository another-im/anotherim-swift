import Foundation

/// An `xmpp:` link (RFC 5122, XEP-0147 query types): whom it names and
/// what it asks of the app. A link the app has no answer for is `other`.
public struct XMPPLink: Equatable, Sendable {
    public enum Action: Equatable, Sendable {
        /// No query, or `?message`: the chat, with the words to put in the field.
        case chat(body: String?)
        /// `?join`: a room, with its password when the link has one.
        case join(password: String?)
        /// `?roster` or `?subscribe` without an invitation's token: someone to add.
        case addContact(name: String?)
        /// `?roster;preauth=…` (XEP-0379): someone's invitation, accepted once the user agrees.
        case invitation
        /// Anything else (`login`, `register`, an invitation, `omemo-sid-…` keys): its query type.
        case other(String)
    }

    /// The bare address, percent-decoded.
    public var jid: String
    public var action: Action

    public init(jid: String, action: Action) {
        (self.jid, self.action) = (jid, action)
    }

    public init?(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.lowercased().hasPrefix("xmpp:") else { return nil }
        var rest = String(trimmed.dropFirst(5))
        // `xmpp://authority/jid`: the authority names our own account, which the app picks itself.
        if rest.hasPrefix("//"), let slash = rest.dropFirst(2).firstIndex(of: "/") { rest = String(rest[rest.index(after: slash)...]) }
        let parts = rest.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        guard let jid = parts[0].removingPercentEncoding, !jid.isEmpty else { return nil }
        let query = parts.count > 1 ? parts[1].split(separator: ";").map(String.init) : []
        let type = query.first ?? ""
        var params: [String: String] = [:]
        for pair in query.dropFirst() {
            let kv = pair.split(separator: "=", maxSplits: 1)
            guard kv.count == 2 else { continue }
            params[String(kv[0])] = String(kv[1]).removingPercentEncoding
        }
        self.jid = jid
        switch type {
        case "", "message": action = .chat(body: params["body"])
        case "join": action = .join(password: params["password"])
        case "roster", "subscribe": action = params["preauth"] == nil ? .addContact(name: params["name"]) : .invitation
        default: action = .other(type)
        }
    }
}
