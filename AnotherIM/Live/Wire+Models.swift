import AnotherModels
import Foundation

// The backend's rows in the new screens' terms: one place for each, the
// chat list's and (phase 3) the transcript's.

extension MessageItem {
    /// A history row; `me` names our own messages.
    init(_ wire: TackyMessage, me: String, inRoom: Bool) {
        let mine = wire.isOutgoing
        let sender = Sender(
            jid: mine ? me : (inRoom ? wire.fromJID : ChatEntry.stripJoin(wire.jid)),
            name: mine ? "You" : (inRoom ? (wire.nick.isEmpty ? wire.fromJID : wire.nick) : ""),
            isMe: mine
        )
        let content = wire.content
        var kind = MessageItem.Kind.text
        var attachments: [Attachment] = []
        if wire.retracted {
            kind = .retracted
        } else if !wire.unreadable.isEmpty || content?.type == .unreadable {
            kind = .unreadable(count: 1)
        } else if let content {
            switch content.type {
            case .media:
                kind = .media
                attachments = content.attachments.map { file in
                    Attachment(
                        kind: Attachment.Kind(kind: file.kind, type: file.type, mime: file.mime),
                        name: file.name, mime: file.mime, size: file.size > 0 ? file.size : nil,
                        duration: file.durationMilliseconds > 0 ? Double(file.durationMilliseconds) / 1000 : nil
                    )
                }

            case .call:
                kind = .call(CallLog(state: content.state, direction: content.direction, video: content.video, durationMilliseconds: content.durationMilliseconds))

            case .invite:
                kind = .invitation(room: content.room, video: nil)

            case .callInvite:
                kind = .invitation(room: content.room, video: content.video)

            case .omemoSession:
                kind = .notice

            case .text, .unreadable, .other:
                kind = .text
            }
        }
        self.init(
            key: wire.timestamp,
            ownID: wire.ownID,
            sender: sender,
            kind: kind,
            body: wire.body,
            attachments: attachments,
            delivery: mine ? Delivery(server: wire.serverStatus, remote: wire.remoteStatus) : nil,
            edited: wire.edited
        )
    }
}

extension ChatSummary {
    /// A `chatlist` row of `account`; rooms by their bare address, `?join` left to the calls.
    init(_ entry: ChatEntry, account: String) {
        let bare = entry.bareJID
        let last = entry.lastMessage.map { MessageItem($0, me: account, inRoom: entry.isRoom) }
        let name = entry.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let presence = entry.raw["presence"].stringValue
        self.init(
            id: ChatID(account: account, jid: bare),
            title: name.isEmpty ? (bare.split(separator: "@").first.map(String.init) ?? bare) : name,
            isRoom: entry.isRoom,
            presence: entry.isRoom ? nil : Presence(chatListShow: presence),
            roomState: entry.isRoom ? AnotherModels.RoomState(rawValue: entry.roomState) : nil,
            last: last.map { MessagePreview($0, inRoom: entry.isRoom) },
            date: entry.lastActivityDate,
            unread: entry.unread,
            unreadMentions: entry.unreadMentions,
            pinned: entry.pinned,
            mute: Mute(muted: entry.muted, until: entry.mutedUntil),
            draft: entry.draft.isEmpty ? nil : entry.draft,
            encrypted: entry.lastMessage?.encryption == "omemo",
            invited: entry.invited,
            blocked: entry.blocked,
            isSelf: entry.selfChat || bare == account,
            notify: entry.isRoom ? (entry.muted && entry.notify == "none" ? NotifyLevel.none : entry.muted ? .mentions : .all) : nil,
            draftDate: entry.draftDate,
            lastDelivery: last?.delivery,
            lastKey: entry.lastMessage?.timestamp
        )
    }

    /// The chat's address on the wire: a room's with its `?join`.
    var wireJID: String { isRoom ? "\(id.jid)?join" : id.jid }
}
