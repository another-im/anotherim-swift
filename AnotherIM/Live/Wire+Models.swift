import AnotherFormat
import AnotherModels
import Foundation

// The backend's rows in the new screens' terms: one place for each, the
// chat list's and (phase 3) the transcript's.

extension MessageItem {
    /// A chat's disappearing-messages timer changed (XEP-0466), as anotherim-js words it.
    static func timerNotice(seconds: Int, mine: Bool, name: String) -> String {
        guard seconds > 0 else {
            return mine ? String(localized: "You turned off disappearing messages") : String(localized: "\(name) turned off disappearing messages")
        }
        let time = Duration.seconds(seconds).formatted(.units(allowed: [.weeks, .days, .hours, .minutes, .seconds], width: .wide, maximumUnitCount: 1))
        return mine ? String(localized: "You set messages to disappear after \(time)") : String(localized: "\(name) set messages to disappear after \(time)")
    }

    /// A history row; `me` names our own messages.
    init(_ wire: TackyMessage, me: String, inRoom: Bool) {
        let mine = wire.isOutgoing
        let sender = Sender(
            jid: mine ? me : (inRoom ? wire.fromJID : ChatEntry.stripJoin(wire.jid)),
            name: mine ? String(localized: "You") : (inRoom ? (wire.nick.isEmpty ? wire.fromJID : wire.nick) : ""),
            isMe: mine
        )
        let content = wire.content
        var kind = MessageItem.Kind.text
        var attachments: [Attachment] = []
        var body = wire.body
        if wire.retracted {
            kind = .retracted
        } else if wire.isUnreadableRun {
            kind = .unreadable(count: max(1, content?.count ?? 1))
        } else if !wire.unreadable.isEmpty {
            kind = .unreadable(count: 1)
        } else if let content {
            switch content.type {
            case .media:
                kind = .media
                body = content.caption.isEmpty ? wire.body : content.caption
                attachments = content.attachments.map(Attachment.init)
                if attachments.count == 1, attachments[0].kind == .sticker { kind = .sticker(emoji: body.isEmpty ? nil : body) }

            case .call:
                kind = .call(CallLog(state: content.state, direction: content.direction, video: content.video, durationMilliseconds: content.durationMilliseconds))

            case .invite:
                kind = .invitation(room: content.room, video: nil)

            case .callInvite:
                kind = .invitation(room: content.room, video: content.video)

            case .omemoSession:
                kind = .notice

            case .location:
                if let lat = content.latitude, let lon = content.longitude {
                    kind = .location(Place(latitude: lat, longitude: lon, accuracy: content.accuracy, name: content.name, address: content.address))
                }

            case .contact:
                kind = .contact(ContactCard(jid: content.jid, name: content.name, phones: content.phones))

            case .ephemeralTimer:
                kind = .notice
                body = Self.timerNotice(seconds: content.seconds, mine: content.own || mine, name: sender.name.isEmpty ? (sender.jid.split(separator: "@").first.map(String.init) ?? sender.jid) : sender.name)

            case .poll:
                if let poll = content.poll {
                    kind = .poll(Poll(
                        id: poll.id, question: poll.question, description: poll.description ?? "",
                        options: poll.options.map { Poll.Option(emoji: $0.emoji, label: $0.label, count: $0.count) },
                        allowMultiple: poll.allowMultiple, hideResults: poll.hideResults,
                        // Microseconds, as every stamp of the backend's.
                        deadline: poll.deadline.map { Date(microseconds: $0) },
                        closed: poll.closed, closes: !(poll.closes ?? "").isEmpty, unverified: poll.verified == false,
                        mine: poll.myChoices, total: poll.total
                    ))
                }

            case .text, .unreadable, .other:
                kind = .text
            }
        }
        var reply: Reply?
        if wire.replyToTimestamp != 0 || !wire.replyID.isEmpty {
            let author = wire.replyAuthorJID
            let name = author == me ? String(localized: "You") : (RoomAddress.nick(ofOccupant: author) ?? author.split(separator: "@").first.map(String.init) ?? author)
            reply = Reply(
                key: wire.replyToTimestamp == 0 ? nil : wire.replyToTimestamp, author: name, authorJID: author,
                preview: MessagePreview(replyKind: wire.replyKind, text: wire.replyBody)
            )
        }
        self.init(
            key: wire.timestamp,
            ownID: wire.ownID,
            sender: sender,
            kind: kind,
            body: body,
            attachments: attachments,
            reply: reply,
            forward: wire.forwardAuthor.isEmpty ? nil : Forward(author: wire.forwardAuthor, date: wire.forwardDate > 0 ? Date(timeIntervalSince1970: Double(wire.forwardDate)) : nil),
            reactions: wire.reactions.sorted { $0.key < $1.key }.map { Reaction(emoji: $0.key, reactors: $0.value.reactors, mine: $0.value.mine) },
            delivery: mine ? Delivery(server: wire.serverStatus, remote: wire.remoteStatus) : nil,
            failReason: wire.serverStatus == "failed" ? [wire.error, wire.failReason].first { !$0.isEmpty } : nil,
            edited: wire.edited,
            encryption: wire.encryption == "omemo" ? .omemo : .none
        )
        styled = Self.styled(wire.styled)
        mentions = wire.mentions.compactMap { mention in
            guard mention.end > mention.begin else { return nil }
            return Mention(range: mention.begin ..< mention.end, target: mention.jid ?? mention.uri)
        }
        mentionsMe = wire.mentionsMe
        untrustedSender = wire.raw["untrusted_sender"].boolValue
        leftOut = wire.raw["omemo_left_out"].stringArray
        actions = wire.raw["actions"].arrayValue.map { QuickAction(id: $0["id"].stringValue, label: $0["label"].stringValue) }
        responses = wire.raw["responses"].arrayValue.map { QuickResponse(label: $0["label"].stringValue, value: $0["value"].stringValue) }
        hasHistory = wire.hasHistory
        rowID = wire.rowID
        encryptFailed = mine && wire.serverStatus == "failed" && wire.failReason == "encrypt"
        links = wire.raw["link_metadata"].arrayValue.compactMap { item in
            guard let url = URL(string: item["url"].stringValue) else { return nil }
            return LinkPreview(
                url: url, title: item["title"].stringValue, summary: item["description"].stringValue,
                site: item["site"].stringValue, image: Self.dataURI(item["image"].stringValue)
            )
        }
    }

    /// libtacky's `styled` tree (XEP-0393), nil when the row has none.
    static func styled(_ value: JSONValue) -> [StyledBlock]? {
        let blocks = value.arrayValue
        guard !blocks.isEmpty else { return nil }
        return blocks.map(block)
    }

    private static func block(_ value: JSONValue) -> StyledBlock {
        switch value["kind"].stringValue {
        case "quote": .quote(value["blocks"].arrayValue.map(block))
        case "pre": .pre(value["text"].stringValue)
        default: .plain(value["runs"].arrayValue.map { run in
            StyledRun(text: run["text"].stringValue, styles: Set(run["styles"].stringArray.compactMap(StyledRun.Style.init(rawValue:))), marker: run["marker"].boolValue)
        })
        }
    }

    /// A `data:` URI's bytes.
    static func dataURI(_ text: String) -> Data? {
        guard text.hasPrefix("data:"), let comma = text.firstIndex(of: ",") else { return nil }
        let payload = String(text[text.index(after: comma)...])
        return text[..<comma].hasSuffix(";base64") ? Data(base64Encoded: payload) : payload.removingPercentEncoding?.data(using: .utf8)
    }
}

extension Attachment {
    /// A file of a row: its box from the thumbnail's sides, its tiny preview from the data URI.
    init(_ file: TackyAttachment) {
        self.init(
            kind: Attachment.Kind(kind: file.kind, type: file.type, mime: file.mime, name: file.name),
            name: file.name, mime: file.mime, size: file.size > 0 ? file.size : nil,
            aspect: file.thumbWidth > 0 && file.thumbHeight > 0 ? Double(file.thumbWidth) / Double(file.thumbHeight) : nil,
            duration: file.durationMilliseconds > 0 ? Double(file.durationMilliseconds) / 1000 : nil,
            thumbnail: MessageItem.dataURI(file.thumb),
            url: URL(string: file.url)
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
        address = entry.nameUnvouched ? bare : nil
        groups = entry.raw["groups"].stringArray
    }

    /// The chat's address on the wire: a room's with its `?join`.
    var wireJID: String { isRoom ? "\(id.jid)?join" : id.jid }
}

extension AnotherFormat.DataForm {
    /// A wire form with the pictures its fields point at (a CAPTCHA, a QR code to scan), as DataFormView draws it.
    init(_ wire: TackyTypes.DataForm, media: [String: TackyTypes.AdhocStageMedia] = [:]) {
        self.init(title: wire.title ?? "", instructions: wire.instructions ?? "", fields: wire.fields.map { field in
            let variable = field.var ?? ""
            return FormField(
                variable: variable, kind: FormField.Kind(field.type), label: field.label, description: field.desc ?? "",
                required: field.required, values: field.value,
                options: (field.options ?? []).map { FormField.Option(label: $0.label ?? "", value: $0.value ?? "") },
                media: media[variable]?.data.flatMap { Data(base64Encoded: $0) }
            )
        })
    }
}
