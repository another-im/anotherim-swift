import Foundation

// MARK: - What the rebuilt chat screen (AnotherIM/UI/Chat) asks of the model

extension ChatViewModel {
    /// What the message menu offers about pins: for this account, and for both or everyone where we may.
    func pinMenu(_ message: TackyMessage) -> ChatPinMenu {
        ChatPinMenu(
            canPin: ChatPinsModel.canPin(message),
            mine: pins.isPinnedForMe(message),
            shared: pins.isPinnedShared(message),
            canShare: canPinShared,
            forEveryone: pins.sharedIsForEveryone
        )
    }

    /// What a room message's menu offers of hiding its sender (anotherim-js hide-sender.ts): Hide messages from
    /// ‹nick› on another's message, for anyone in the room but a visitor; Show or Hide, and Stop hiding, once hidden
    func hideMenu(_ message: TackyMessage) -> ChatHideMenu {
        guard let hidden, let room, let sender = ChatHiddenSenders.sender(of: message, realJID: { room.authors.realJIDs[$0] }) else { return .none }
        if hidden.hides(sender) { return hidden.isShown(message) ? .shown : .folded }
        // a visitor has no voice in the room, and no hiding either
        guard !room.abilities.canRequestVoice else { return .none }
        return .offer(nick: sender.nick)
    }

    func hide(_ act: ChatHideAct, on message: TackyMessage) {
        guard let hidden, let room, let sender = ChatHiddenSenders.sender(of: message, realJID: { room.authors.realJIDs[$0] }) else { return }
        switch act {
        case .hide: hidden.hide(sender)
        case .stop: hidden.unhide(sender)
        case .show: hidden.show(message)
        case .fold: hidden.fold(message)
        }
    }

    /// What a link tapped in a bubble's words opens (`BodyLinks`): a mention the person, an `xmpp:`
    /// address the app's own links, anything else the system.
    enum LinkTarget: Equatable {
        /// a room's occupant or member, by nick
        case member(String)
        /// a member out of the room, by address
        case memberAddress(String)
        case contact(BareJID)
        /// an `xmpp:` link for the app's own links (`AppEnvironment.links`)
        case xmpp(String)
        /// words standing for an address that is not them: asked about first, the address shown
        case hidden(URL)
        case system
        /// a mention of the whole room, a role or ourselves: nothing to open
        case nothing
    }

    func linkTarget(_ url: URL) -> LinkTarget {
        if let uri = BodyLinks.mentionURI(of: url) {
            if let room, let nick = RoomMentions.nick(fromURI: uri, room: room.roomJID) { return .member(nick) }
            let address = uri.dropFirst("xmpp:".count).prefix { $0 != "?" }
            guard uri.lowercased().hasPrefix("xmpp:"), let jid = try? BareJID(String(address)), jid != owner else { return .nothing }
            if let room, room.state.mentionCandidates.contains(where: { $0.jid == jid.rawValue }) { return .memberAddress(jid.rawValue) }
            return .contact(jid)
        }
        if let address = BodyLinks.hiddenAddress(of: url) { return .hidden(address) }
        return url.scheme?.lowercased() == "xmpp" ? .xmpp(url.absoluteString) : .system
    }

    /// A room member's `@nick` the sender's app sent as words only, to be marked as a mention; none
    /// outside a room.
    func nickMentions(in body: String) -> [TackyTypes.Mention] {
        guard let room, body.contains("@") else { return [] }
        // the nicks sorted once per change of the room: every bubble asks
        return RoomMentions.mentions(in: body, room: room.roomJID, nicks: room.mentionNicks)
    }

    /// The rows naming us past the read point, oldest first: the @ button's count.
    var unreadMentions: [Int64] {
        mentions.unread
    }

    struct ClearJoinAsk: Equatable {
        let message: TackyMessage
        let video: Bool
    }

    /// The join from a call invite's row, awaited: whether it went out (the call screen opens then). A refusal for
    /// want of encryption is `clearJoinAsk`, any other is said in `lastError`.
    func joinFromInvite(_ message: TackyMessage, video: Bool) async -> Bool {
        switch await joinCall(from: message, video: video, allowClear: false) {
        case .joined:
            return true

        case .notEncrypted:
            clearJoinAsk = ClearJoinAsk(message: message, video: video)
            return false

        case .failed:
            return false
        }
    }

    /// The yes to "Call without encryption?" for the refused join, awaited: the invite's message once joined, whose
    /// call screen opens.
    func joinCallWithoutEncryption() async -> TackyMessage? {
        guard let ask = clearJoinAsk else { return nil }
        clearJoinAsk = nil
        guard await joinCall(from: ask.message, video: ask.video, allowClear: true) == .joined else { return nil }
        return ask.message
    }
}
