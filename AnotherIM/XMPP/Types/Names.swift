import Foundation

/// Who wrote a message, by one rule (anotherim-js state/authors.ts `authorOf`): the name libtacky's
/// `author get` gives the sender, else the message's nick, else the resource of `room/nick`, else the
/// local part. `names` is a chat's `author get` map, `from_jid` → name.
enum MessageAuthors {
    /// The map's name for `from`; nil when it has none, or only the bare JID it stands in with.
    static func knownName(_ names: [String: String], from: String) -> String? {
        guard let named = names[from], !named.isEmpty else { return nil }
        return named.lowercased() == JIDText.bare(from).lowercased() ? nil : named
    }

    /// Never empty for a sender, and never the bare JID.
    static func authorOf(_ names: [String: String], from: String, nick: String = "") -> String {
        guard !from.isEmpty else { return nick }
        if let named = knownName(names, from: from) { return named }
        if !nick.isEmpty { return nick }
        if let resource = JIDText.resource(from) { return resource }
        return JIDText.localpart(JIDText.bare(from))
    }
}

/// A contact's name, by one chain everywhere: the user's own name for them in the roster, the nick
/// they publish, their vCard's full name, its nickname, the name libtacky gave the chat, else the
/// local part of the address (anotherim-js state/member-name.ts).
enum PeerName {
    /// The first name any source gives; nil when none does. A name that is only the address is none.
    static func known(
        jid: String, roster: String? = nil, nick: String? = nil, vcardFullName: String? = nil,
        vcardNickname: String? = nil, chatName: String? = nil
    ) -> String? {
        let bare = JIDText.bare(jid).lowercased()
        return [roster, nick, vcardFullName, vcardNickname, chatName]
            .lazy
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty && $0.lowercased() != bare }
    }

    static func resolve(
        jid: String, roster: String? = nil, nick: String? = nil, vcardFullName: String? = nil,
        vcardNickname: String? = nil, chatName: String? = nil
    ) -> String {
        known(jid: jid, roster: roster, nick: nick, vcardFullName: vcardFullName, vcardNickname: vcardNickname, chatName: chatName)
            ?? JIDText.localpart(JIDText.bare(jid))
    }
}
