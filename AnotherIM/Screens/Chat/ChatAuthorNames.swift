import Foundation

/// The names a chat gives the people in it: a message's author, the one a reply quotes, the one a reply
/// bar names, a reactor, a forward's source (anotherim-js message-feed.ts, chat-view.ts, room-views.ts,
/// state/forward.ts). `authors` is libtacky's `author get` map, `from_jid` → name.
@MainActor
struct ChatAuthorNames {
    let owner: BareJID
    let peer: BareJID
    /// The 1:1 peer as the header names them.
    let title: String
    let isGroupChat: Bool
    let authors: [String: String]
    let room: RoomViewModel?

    private var you: String { String(localized: .chatMessageYou) }

    /// A message or reaction of ours: our account, or our nick in the room.
    func isOwn(_ from: String) -> Bool {
        if let room, let nick = RoomAddress.nick(ofOccupant: from) { return nick == room.state.me.nick }
        return JIDText.bare(from).lowercased() == owner.rawValue
    }

    /// One sender's name (`MessageAuthors.authorOf`): the 1:1 peer as the header names them, a room's
    /// real JID as the member it is when libtacky's map has no name for it.
    func author(_ from: String, nick: String = "") -> String {
        if !isGroupChat, JIDText.bare(from).lowercased() == peer.rawValue { return title }
        if let named = MessageAuthors.knownName(authors, from: from) { return named }
        if nick.isEmpty, let room, RoomAddress.nick(ofOccupant: from) == nil {
            let member = room.displayName(ofJID: from)
            if member != from, member.lowercased() != JIDText.bare(from).lowercased() { return member }
        }
        return MessageAuthors.authorOf(authors, from: from, nick: nick)
    }

    /// The name the reply quote gives the quoted author.
    func replyAuthor(for message: TackyMessage) -> String {
        let author = message.replyAuthorJID
        if author.isEmpty {
            return isGroupChat || message.replyTo.lowercased() == owner.rawValue ? you : title
        }
        return isOwn(author) ? you : self.author(author)
    }

    /// The bar over the composer naming whom we reply to.
    func replyBar(for message: TackyMessage) -> String {
        if message.isOutgoing { return you }
        guard isGroupChat else { return title }
        return author(message.fromJID.isEmpty ? message.jid : message.fromJID, nick: message.nick)
    }

    /// Who gave a reaction: "You", a room's nick or member, the 1:1 peer as the header names them, else the
    /// name libtacky knows or the address. libtacky lists reactors as it stored them: bare JIDs in a 1:1,
    /// `room/nick` or real JIDs in a room.
    func reactor(_ reactor: String) -> String {
        if isOwn(reactor) { return you }
        if room != nil, let nick = RoomAddress.nick(ofOccupant: reactor) { return nick }
        if isGroupChat { return author(reactor) }
        if JIDText.bare(reactor).lowercased() == peer.rawValue { return title }
        return MessageAuthors.knownName(authors, from: reactor) ?? reactor
    }

    /// Whom a forward in a bubble is from when the message carries no name: "You", the name libtacky
    /// knows, else the address, which a stranger to the chat keeps.
    func forwardedFrom(_ message: TackyMessage) -> String {
        guard message.forwardAuthor.isEmpty, !message.forwardFrom.isEmpty else { return "" }
        let from = message.forwardFrom
        if JIDText.bare(from).lowercased() == owner.rawValue { return you }
        return MessageAuthors.knownName(authors, from: from) ?? from
    }

    /// The author a message we forward on is credited to.
    func forwardAuthor(_ message: TackyMessage) -> String {
        if !message.forwardAuthor.isEmpty { return message.forwardAuthor }
        if !message.forwardFrom.isEmpty {
            return JIDText.bare(message.forwardFrom).lowercased() == owner.rawValue ? you : author(message.forwardFrom)
        }
        if message.isOutgoing { return you }
        return author(message.fromJID.isEmpty ? message.jid : message.fromJID, nick: message.nick)
    }
}
