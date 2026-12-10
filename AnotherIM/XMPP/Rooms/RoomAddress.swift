import Foundation

/// How a XEP-0045 room is addressed (GROUPCHATS-SPEC.md §1): the room itself
/// is `room@service`, its history is the chat `room@service?join`, an
/// occupant is `room@service/nick`. Everything here is plain string work, so
/// the rules are one place and tested on their own.
enum RoomAddress {
    static let joinSuffix = "?join"

    /// The room's bare JID, lowercased, from a room, its chat or an occupant JID.
    static func room(_ jid: String) -> String {
        let bare = ChatEntry.stripJoin(jid.trimmingCharacters(in: .whitespacesAndNewlines))
        let withoutNick = bare.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? bare
        return withoutNick.lowercased()
    }

    /// Whether two chat JIDs name the same conversation: a room's chat with
    /// or without `?join`, a contact's in any case. An occupant (`room/nick`,
    /// a private message) is a conversation of its own.
    static func sameChat(_ lhs: String, _ rhs: String) -> Bool {
        let left = ChatEntry.stripJoin(lhs.trimmingCharacters(in: .whitespacesAndNewlines)).lowercased()
        let right = ChatEntry.stripJoin(rhs.trimmingCharacters(in: .whitespacesAndNewlines)).lowercased()
        return !left.isEmpty && left == right
    }

    /// The chat a room's history is kept under: `room@service?join`.
    static func chat(_ room: String) -> String {
        Self.room(room) + joinSuffix
    }

    /// `room@service/nick`: the occupant, for a private message through the room.
    static func occupant(room: String, nick: String) -> String {
        "\(Self.room(room))/\(nick)"
    }

    /// The nick of an occupant JID (everything after the first `/`); `nil` for a bare JID.
    static func nick(ofOccupant jid: String) -> String? {
        guard let slash = jid.firstIndex(of: "/") else { return nil }
        let nick = String(jid[jid.index(after: slash)...])
        return nick.isEmpty ? nil : nick
    }

    /// A user's input naming a room: `room@service`, `xmpp:room@service?join`,
    /// `xmpp:room@service?join;password=secret`, percent-escapes undone.
    struct Parsed: Equatable, Sendable {
        let room: String
        let password: String?
    }

    static func parse(_ input: String) -> Parsed? {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        var password: String?
        if text.lowercased().hasPrefix("xmpp:") {
            text = String(text.dropFirst("xmpp:".count))
            if text.hasPrefix("//") {
                // RFC 5122's authority form (`xmpp://acc/room?join`): the account is not ours to pick.
                let rest = text.dropFirst(2)
                guard let slash = rest.firstIndex(of: "/") else { return nil }
                text = String(rest[rest.index(after: slash)...])
            }
            if let question = text.firstIndex(of: "?") {
                let query = text[text.index(after: question)...]
                text = String(text[..<question])
                let parts = query.split(separator: ";").map(String.init)
                // Only a `join` action names a room; `message`, `subscribe`, … do not.
                guard let action = parts.first?.lowercased(), action == "join" else { return nil }
                for part in parts.dropFirst() {
                    let pair = part.split(separator: "=", maxSplits: 1).map(String.init)
                    if pair.count == 2, pair[0].lowercased() == "password" {
                        password = pair[1].removingPercentEncoding ?? pair[1]
                    }
                }
            }
            text = text.removingPercentEncoding ?? text
        } else if text.hasSuffix(joinSuffix) {
            text = String(text.dropLast(joinSuffix.count))
        }
        guard !text.contains("/"), let jid = try? BareJID(text), let local = jid.localpart, isValidLocalpart(local) else {
            return nil
        }
        return Parsed(room: jid.rawValue, password: password?.isEmpty == true ? nil : password)
    }

    /// RFC 7622's localpart, as far as a room name goes: not empty, no
    /// whitespace or `" & ' / : < > @`, at most 1023 bytes.
    static func isValidLocalpart(_ localpart: String) -> Bool {
        guard !localpart.isEmpty, localpart.utf8.count <= 1023 else { return false }
        let forbidden = CharacterSet(charactersIn: "\"&'/:<>@").union(.whitespacesAndNewlines).union(.controlCharacters)
        return localpart.unicodeScalars.allSatisfy { !forbidden.contains($0) }
    }

    /// A localpart nobody will guess: `length` characters of RFC 4648's
    /// base32 alphabet, lowercased.
    static func randomLocalpart<Generator: RandomNumberGenerator>(length: Int = 12, using generator: inout Generator) -> String {
        let alphabet = Array("abcdefghijklmnopqrstuvwxyz234567")
        return String((0 ..< max(1, length)).map { _ in alphabet[Int.random(in: 0 ..< alphabet.count, using: &generator)] })
    }

    static func randomLocalpart(length: Int = 12) -> String {
        var generator = SystemRandomNumberGenerator()
        return randomLocalpart(length: length, using: &generator)
    }

    /// The share link of a room: `xmpp:room@service?join`. It admits only
    /// where the room lets anyone in (XEP-0488 token links are reserved).
    /// XEP-0488's feature: the room hands out invite tokens, taken where a password goes
    static let tokenInviteFeature = "urn:xmpp:muc-token-invite:0"

    /// the link that joins `room` with `password`, a token or the room's own (`muc join_by_link`)
    static func joinURI(_ room: String, password: String) -> String {
        let encoded = password.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? password
        return "xmpp:\(Self.room(room))?join;password=\(encoded)"
    }

    /// What of a link's password a bookmark keeps: the room's own password,
    /// never an invite token, which would fail every later join once it
    /// expired. Told apart as libtacky does: a password-protected room that
    /// hands out no tokens took it as its password; a room whose answer is
    /// not known keeps nothing (anotherim-js state/chat-actions.ts `#linkPassword`).
    static func bookmarkPassword(_ password: String, info: TackyTypes.MucRoomInfo?) -> String {
        guard !password.isEmpty, let info, info.fetched, info.passwordProtected else { return "" }
        return info.features.contains(tokenInviteFeature) ? "" : password
    }

    static func shareURI(_ room: String) -> String {
        "xmpp:\(Self.room(room))?join"
    }
}
