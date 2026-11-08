import AnotherModels
import ConversationCore
import Foundation

extension ConversationClient {
    /// An open chat over the backend: pages and jumps through `message
    /// history`/`goto`, its events, the sends, read marks, drafts and files
    /// (`AttachmentService`, by the file's URL). A room is written to as
    /// `room@service?join`; whether a chat is one is learnt when its header
    /// is read, which the screen does first.
    @MainActor
    // swiftlint:disable:next function_body_length
    static func live(_ env: AppEnvironment, context: LiveConversations) -> ConversationClient {
        func wire<T>(_ work: () async throws -> T) async throws -> T {
            do { return try await work() } catch is CancellationError { throw CancellationError() } catch { throw XMPPError.from(error) }
        }

        return ConversationClient(
            header: { chat in await context.header(chat) },
            history: { chat, page, direction in
                let api = try env.api()
                let rows: [TackyMessage]
                do {
                    switch page {
                    case .latest:
                        rows = try await api.messageHistory(chat.account, chat: context.wire(chat), tag: context.tag(chat, direction))
                    case .before(let key):
                        rows = try await api.messageHistory(chat.account, chat: context.wire(chat), tag: context.tag(chat, direction), before: key)
                    case .after(let key):
                        rows = try await api.messageHistory(chat.account, chat: context.wire(chat), tag: context.tag(chat, direction), after: key)
                    }
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    throw XMPPError.from(error)
                }
                return context.items(rows, chat: chat)
            },
            jump: { chat, target in
                let api = try env.api()
                let tag = context.tag(chat, .jump)
                let result: GotoResult
                do {
                    switch target {
                    case .key(let key):
                        result = try await api.messageGoto(chat.account, chat: context.wire(chat), date: key, tag: tag)
                    case .reply(let row):
                        guard let wire = context.wireMessage(row.key, chat: chat), !wire.replyID.isEmpty else {
                            return JumpResult(anchor: nil, messages: [])
                        }
                        result = try await api.messageGotoReply(chat.account, chat: context.wire(chat), replyID: wire.replyID, replyTo: wire.replyTo, tag: tag)
                    }
                } catch {
                    throw XMPPError.from(error)
                }
                return JumpResult(
                    anchor: result.anchor == 0 ? nil : result.anchor,
                    messages: context.items(result.messages, chat: chat),
                    reachesOldest: result.boundedBefore,
                    reachesNewest: result.boundedAfter
                )
            },
            cancel: { chat, direction in
                await (try? env.api())?.messageCancel(chat.account, tag: context.tag(chat, direction))
            },
            events: { chat in context.events(chat) },
            send: { chat, message in
                let api = try env.api()
                let isRoom = context.isRoom(chat)
                let body = isRoom ? RoomMentions.xmlSafe(message.text) : message.text
                let nicks = context.members[chat]?.map(\.nick) ?? []
                let mentions = isRoom ? RoomMentions.mentions(in: body, room: chat.jid, nicks: nicks) : []
                do {
                    _ = try await api.messageSend(chat.account, chat: context.wire(chat), body: body, replyToTimestamp: message.reply, mentions: mentions, silent: message.silent, linkPreview: message.linkPreview, at: message.at.map { Int64($0.timeIntervalSince1970 * 1_000_000) })
                } catch {
                    throw XMPPError.from(error)
                }
            },
            edit: { chat, message, text in
                let api = try env.api()
                if message.kind == .media {
                    do {
                        try await api.messageSetCaption(chat.account, chat: context.wire(chat), timestamp: message.key, caption: text)
                    } catch {
                        throw XMPPError.from(error)
                    }
                } else if !text.isEmpty {
                    await api.messageEdit(chat.account, chat: context.wire(chat), timestamp: message.key, body: text)
                }
            },
            retract: { chat, message in
                await (try? env.api())?.messageRetract(chat.account, chat: context.wire(chat), timestamp: message.key)
            },
            react: { chat, message, emoji in
                do {
                    try await env.api().messageReact(chat.account, chat: context.wire(chat), timestamp: message.key, emoji: emoji)
                } catch {
                    throw XMPPError.from(error)
                }
            },
            resend: { chat, message in
                guard let api = try? env.api() else { return }
                // A file that never reached the server goes up again; the rest is sent again.
                if let file = context.wireMessage(message.key, chat: chat)?.attachments.first, file.url.isEmpty, !file.path.isEmpty {
                    await api.messageRetryUpload(chat.account, chat: context.wire(chat), timestamp: message.key)
                } else {
                    await api.messageResend(chat.account, chat: context.wire(chat), timestamp: message.key)
                }
            },
            forward: { chat, message, target in
                let to = context.isRoom(target) ? RoomAddress.chat(target.jid) : target.jid
                await (try? env.api())?.messageForward(chat.account, chat: context.wire(chat), timestamp: message.key, to: to)
            },
            sendFiles: { chat, files, caption in
                try await wire {
                    let service = try env.attachmentService()
                    let account = try BareJID(chat.account)
                    let picked = try files.map { file in
                        try PickedAttachment.file(file.url, name: file.name, declaredMIME: file.mime, temporary: true)
                    }
                    let words = caption.isEmpty ? nil : caption
                    if picked.count > 1, picked.allSatisfy({ $0.mime.hasPrefix("image/") || $0.mime.hasPrefix("video/") }) {
                        try await service.sendAlbum(picked, caption: words, account: account, chat: context.wire(chat))
                    } else {
                        for (index, item) in picked.enumerated() {
                            let one = index == 0 && words != nil
                                ? try PickedAttachment.file(files[index].url, name: files[index].name, declaredMIME: files[index].mime, caption: words, temporary: true)
                                : item
                            try await service.send(one, account: account, chat: context.wire(chat))
                        }
                    }
                }
            },
            sendVoice: { chat, file, duration in
                do {
                    try await env.attachmentService().sendVoiceNote(
                        fileURL: file, durationMilliseconds: Int64(duration * 1000), account: BareJID(chat.account), chat: context.wire(chat)
                    )
                } catch {
                    throw XMPPError.from(error)
                }
            },
            revisions: { chat, message in
                let rows = try await wire { try await env.api().messageRevisions(chat.account, chat: context.wire(chat), timestamp: message.key) }
                return rows.map { Revision(date: Date(microseconds: $0.timestamp), body: $0.body) }
            },
            readers: { chat, message in
                guard let api = try? env.api(),
                      let readers = try? await api.backend.call(TackyWire.Message.readers(acc: chat.account, chat: context.wire(chat), timestamp: message.key))
                else { return [] }
                return readers.map { $0.nick.isEmpty ? $0.reader : $0.nick }
            },
            markRead: { chat, key in
                guard let api = try? env.api() else { return }
                await api.messageMarkOwnRead(chat.account, chat: context.wire(chat), timestamp: key)
                // XEP-0333 displayed markers are a 1:1's.
                if !context.isRoom(chat) { await api.messageMarkDisplayed(chat.account, chat: context.wire(chat), timestamp: key) }
            },
            chatState: { chat, state in
                guard !context.isSelf(chat) else { return }
                await (try? env.api())?.messageChatState(chat.account, chat: context.wire(chat), state: state)
            },
            draft: { chat in
                guard let drafts = try? await env.api().chatDrafts(chat.account), let draft = drafts[context.wire(chat)] ?? drafts[chat.jid] else {
                    return ("", nil)
                }
                return (draft.text, DraftSync.date(fromStamp: draft.stamp))
            },
            saveDraft: { chat, text in
                await (try? env.api())?.chatDraft(chat.account, jid: context.wire(chat), text: text)
            },
            setEncrypted: { chat, on in
                guard let api = try? env.api() else { return }
                _ = try? await api.omemoSetEnabledChecked(chat.account, jid: chat.jid, enabled: on)
                await context.refreshHeader(chat)
            },
            media: { chat, message, index in await context.media(chat, message, index) },
            mediaChanges: { chat, message, index in context.mediaChanges(chat, message, index) },
            fetchMedia: { chat, message, index in
                guard let file = context.attachment(message, index), let service = try? env.attachmentService(),
                      let account = try? BareJID(chat.account), let peer = try? BareJID(chat.jid)
                else { return }
                await service.fetch(file, account: account, chat: peer, automatic: false)
            },
            acceptInvitation: { chat, message in
                do {
                    let api = try env.api()
                    if case .invitation(_, let video?) = message.kind {
                        try await api.groupcallJoin(chat.account, chat: context.wire(chat), timestamp: message.key, video: video)
                    } else {
                        try await api.mucAcceptInvite(chat.account, chat: context.wire(chat), timestamp: message.key)
                    }
                } catch {
                    throw XMPPError.from(error)
                }
            },
            declineInvitation: { chat, message in
                do {
                    let api = try env.api()
                    if case .invitation(_, .some) = message.kind {
                        try await api.groupcallDecline(chat.account, chat: context.wire(chat), timestamp: message.key)
                    } else {
                        try await api.mucDeclineInvite(chat.account, chat: context.wire(chat), timestamp: message.key)
                    }
                } catch {
                    throw XMPPError.from(error)
                }
            },
            search: { chat, query in
                let page = try await wire {
                    let api = try env.api()
                    let tag = context.tag(chat, .jump) + "/search"
                    await api.messageCancel(chat.account, tag: tag)
                    return try await api.messageSearch(chat.account, chat: context.wire(chat), query: query, limit: 50, tag: tag)
                }
                let isRoom = context.isRoom(chat)
                return page.messages.map { wire in
                    MessageHit(chat: chat, key: wire.timestamp, isRoom: isRoom, preview: MessagePreview(MessageItem(wire, me: chat.account, inRoom: isRoom), inRoom: isRoom))
                }
            },
            setPinned: { chat, key, pinned in
                let api = try env.api()
                do {
                    if pinned {
                        _ = try await api.chatPinMessage(chat.account, jid: context.wire(chat), timestamp: key)
                    } else {
                        _ = try await api.chatUnpinMessage(chat.account, jid: context.wire(chat), timestamp: key)
                    }
                } catch {
                    throw XMPPError.from(error)
                }
                await context.refreshHeader(chat)
            },
            addContact: { chat in try await addToRoster(chat, env: env, context: context) },
            block: { chat in
                do {
                    try await env.api().block(chat.account, jids: [chat.jid])
                } catch {
                    throw XMPPError.from(error)
                }
                await context.refreshHeader(chat)
            },
            unblock: { chat in
                do {
                    try await env.api().unblock(chat.account, jids: [chat.jid])
                } catch {
                    throw XMPPError.from(error)
                }
                await context.refreshHeader(chat)
            },
            rejoin: { chat, nick, password in
                let api = try env.api()
                let bookmark = (try? await api.bookmarksGet(chat.account))?.first { $0.jid.lowercased() == chat.jid.lowercased() }
                context.forgetExit(chat)
                // A new nick or password, or a room not set to autojoin: the bookmark is (re)written; else joined again as it is.
                if nick != nil || password != nil || bookmark?.autojoin != true {
                    await api.bookmarksJoin(chat.account, jid: chat.jid, nick: nick ?? bookmark?.nick ?? "", password: password ?? bookmark?.password ?? "")
                } else {
                    do {
                        _ = try await api.backend.request(TackyWire.Bookmarks.forceJoin(acc: chat.account, jid: chat.jid))
                    } catch {
                        throw XMPPError.from(error)
                    }
                }
                await api.chatReopen(chat.account, jid: context.wire(chat))
            },
            groupCall: { chat, video in
                let api = try env.api()
                do {
                    if let room = context.roomCall(chat)?.room {
                        _ = try await api.backend.request(TackyWire.Groupcall.join(acc: chat.account, jid: room, video: video))
                    } else {
                        _ = try await api.backend.request(TackyWire.Groupcall.start(acc: chat.account, chat: chat.jid, video: video))
                    }
                } catch {
                    throw XMPPError.from(error)
                }
            },
            sendPlaintext: { chat, message in
                await (try? env.api())?.messageResend(chat.account, chat: context.wire(chat), timestamp: message.key, plaintext: true)
            },
            filesAllowed: { env.attachmentSettings.accessFromFiles },
            focusesOnOpen: { env.interfaceSettings.chatAutofocus },
            vote: { chat, poll, choices in
                let api = try env.api()
                do {
                    _ = try await api.backend.request(TackyWire.Polls.vote(acc: chat.account, choices: choices, id: poll, jid: context.wire(chat)))
                } catch {
                    throw XMPPError.from(error)
                }
            },
            closePoll: { chat, poll in
                let api = try env.api()
                do {
                    _ = try await api.backend.request(TackyWire.Polls.close(acc: chat.account, id: poll, jid: context.wire(chat)))
                } catch {
                    throw XMPPError.from(error)
                }
            },
            reportSpam: { chat in try await reportAsSpam(env, chat) },
            sendVideoNote: { chat, file, duration in
                do {
                    try await env.attachmentService().sendVideoNote(
                        fileURL: file, durationMilliseconds: Int64(duration * 1000), account: BareJID(chat.account), chat: context.wire(chat)
                    )
                } catch {
                    throw XMPPError.from(error)
                }
            },
            stickerPacks: { account in
                ((try? await env.api().backend.call(TackyWire.Stickers.packs(acc: account))) ?? []).map(StickerPack.init)
            },
            stickerCatalogue: { account in
                do { return try await env.api().backend.call(TackyWire.Stickers.catalogue(acc: account)).map(StickerPack.init) } catch { throw XMPPError.from(error) }
            },
            importStickers: { account, uri in
                do { _ = try await env.api().backend.request(TackyWire.Stickers.importPack(acc: account, uri: uri)) } catch { throw XMPPError.from(error) }
            },
            removeStickers: { account, pack in
                do { _ = try await env.api().backend.request(TackyWire.Stickers.removePack(acc: account, id: pack)) } catch { throw XMPPError.from(error) }
            },
            sendSticker: { chat, pack, sticker in
                do {
                    _ = try await env.api().backend.request(TackyWire.Stickers.send(acc: chat.account, jid: context.wire(chat), packId: pack, stickerId: sticker))
                } catch {
                    throw XMPPError.from(error)
                }
            },
            scheduledMessages: { chat in
                do {
                    let isRoom = context.isRoom(chat)
                    return try await env.api().backend.call(TackyWire.Schedule.list(acc: chat.account, chat: context.wire(chat))).map { row in
                        let item = MessageItem(TackyMessage(row.raw), me: chat.account, inRoom: isRoom)
                        return ScheduledMessage(
                            key: row.timestamp, preview: MessagePreview(item), date: Date(microseconds: row.scheduledAt ?? row.timestamp),
                            failed: row.serverStatus == "failed" ? (row.error ?? "") : nil
                        )
                    }
                } catch {
                    throw XMPPError.from(error)
                }
            },
            sendScheduledNow: { chat, key in
                do { _ = try await env.api().backend.request(TackyWire.Schedule.sendNow(acc: chat.account, chat: context.wire(chat), timestamp: key)) } catch { throw XMPPError.from(error) }
            },
            cancelScheduled: { chat, key in
                do { _ = try await env.api().backend.request(TackyWire.Schedule.cancel(acc: chat.account, chat: context.wire(chat), timestamp: key)) } catch { throw XMPPError.from(error) }
            },
            selectAction: { chat, message, action in
                do {
                    _ = try await env.api().backend.request(TackyWire.Message.selectAction(acc: chat.account, chat: context.wire(chat), id: action, timestamp: message.key))
                } catch {
                    throw XMPPError.from(error)
                }
            },
            attachesLinkPreviews: { env.privacySettings.linkPreviews == "always" },
            previewLink: { chat, url in
                let meta = try await wire { try await env.api().backend.call(TackyWire.Linkmeta.preview(acc: chat.account, url: url.absoluteString)) }
                return LinkPreview(
                    url: URL(string: meta.url) ?? url, title: meta.title ?? "", summary: meta.description ?? "",
                    site: meta.site ?? "", image: MessageItem.dataURI(meta.image ?? "")
                )
            },
            deleteForMe: { chat, messages in
                let ids = messages.map(\.rowID).filter { !$0.isEmpty }
                guard !ids.isEmpty else { return }
                try await wire { try await env.api().messageDelete(chat.account, chat: context.wire(chat), ids: ids) }
            },
            setSharedPin: { chat, rowID, pinned in
                try await wire { _ = try await env.api().chatSetSharedPin(chat.account, jid: context.wire(chat), id: rowID, pinned: pinned) }
            }
        )
    }
}

/// Offline, Add says so rather than doing nothing; the roster push re-reads the header too.
@MainActor
private func addToRoster(_ chat: ChatID, env: AppEnvironment, context: LiveConversations) async throws {
    let runtime = try env.xmppRuntime()
    guard await runtime.state(for: try BareJID(chat.account)).permitsOnlineActions else { throw XMPPError.offline }
    await runtime.api.rosterAdd(chat.account, jid: chat.jid)
    await context.refreshHeader(chat)
}

/// What the live conversations remember between calls: which chats are
/// rooms, their members, the wire rows behind the items (for a reply's ids
/// and the files), and a header channel per open chat.
@MainActor
final class LiveConversations {
    let env: AppEnvironment
    private var rooms = Set<ChatID>()
    private var selves = Set<ChatID>()
    private(set) var members: [ChatID: [Occupant]] = [:]
    private var contacts: [String: Set<String>] = [:]
    private var rows: [ChatID: [Int64: TackyMessage]] = [:]
    private var files: [String: TackyAttachment] = [:]
    /// Every open screen of a chat, by stream: a phone can show one chat in two tabs.
    private var headers: [ChatID: [UUID: AsyncStream<ConversationEvent>.Continuation]] = [:]
    private var lastHeader: [ChatID: ChatHeader] = [:]
    /// The header read a burst of changes waits on: one per chat, however
    /// many screens show it.
    private var pendingHeader: [ChatID: Task<Void, Never>] = [:]
    /// Why we are out of a room, as its events said while the chat was open.
    private var exits: [ChatID: RoomExit] = [:]
    private var nicks: [ChatID: String] = [:]
    /// Chats whose keys were fetched ahead of the first encrypted send, this session.
    private var prepared = Set<ChatID>()

    init(_ env: AppEnvironment) {
        self.env = env
    }

    func isRoom(_ chat: ChatID) -> Bool { rooms.contains(chat) }
    func roomCall(_ chat: ChatID) -> RoomCall? { lastHeader[chat]?.roomCall }
    func forgetExit(_ chat: ChatID) { exits[chat] = nil }
    func isSelf(_ chat: ChatID) -> Bool { selves.contains(chat) }

    /// The chat as `message` frames name it.
    func wire(_ chat: ChatID) -> String {
        isRoom(chat) ? RoomAddress.chat(chat.jid) : chat.jid
    }

    func tag(_ chat: ChatID, _ direction: HistoryDirection) -> String {
        "anotherim/\(chat.jid)/\(direction.rawValue)"
    }

    // MARK: Rows

    func items(_ wires: [TackyMessage], chat: ChatID) -> [MessageItem] {
        let room = isRoom(chat)
        var kept = rows[chat] ?? [:]
        for wire in wires {
            kept[wire.timestamp] = wire
            for file in wire.attachments where !file.url.isEmpty { files[file.url] = file }
        }
        rows[chat] = kept
        autoFetch(wires, chat: chat)
        return wires.map { MessageItem($0, me: chat.account, inRoom: room) }
    }

    func item(_ wire: TackyMessage, chat: ChatID) -> MessageItem {
        items([wire], chat: chat)[0]
    }

    func wireMessage(_ key: Int64, chat: ChatID) -> TackyMessage? {
        rows[chat]?[key]
    }

    func attachment(_ message: MessageItem, _ index: Int) -> TackyAttachment? {
        guard message.attachments.indices.contains(index), let url = message.attachments[index].url?.absoluteString else { return nil }
        return files[url]
    }

    /// Files the download policy takes without asking: our own, and a
    /// contact's; nothing of a blocked chat, nor of a deleted message.
    private func autoFetch(_ wires: [TackyMessage], chat: ChatID) {
        guard lastHeader[chat]?.lock != .blocked else { return }
        guard let service = try? env.attachmentService(), let account = try? BareJID(chat.account), let peer = try? BareJID(chat.jid) else { return }
        let isContact = isRoom(chat) || (contacts[chat.account]?.contains(chat.jid.lowercased()) ?? false)
        let withFiles = wires.filter { !$0.attachments.isEmpty && !$0.retracted }
        guard !withFiles.isEmpty else { return }
        Task {
            for wire in withFiles {
                await service.autoFetchIfAllowed(wire, account: account, chat: peer, isContact: isContact)
            }
        }
    }

    // MARK: Files

    func media(_ chat: ChatID, _ message: MessageItem, _ index: Int) async -> MediaState {
        guard let file = attachment(message, index), let service = try? env.attachmentService(), let account = try? BareJID(chat.account) else {
            return .remote
        }
        return Self.state(await service.state(of: file, account: account))
    }

    func mediaChanges(_ chat: ChatID, _ message: MessageItem, _ index: Int) -> AsyncStream<MediaState> {
        guard let file = attachment(message, index), let service = try? env.attachmentService(), let account = try? BareJID(chat.account) else {
            return AsyncStream { $0.finish() }
        }
        return AsyncStream { continuation in
            let task = Task {
                for await event in await service.events() where event.account == account && event.url == file.url && !event.isUpload {
                    continuation.yield(Self.state(event.state))
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private static func state(_ state: AttachmentState) -> MediaState {
        switch state {
        case .notLoaded: .remote
        case .loading(let fraction): .loading(fraction)
        case .loaded(let file, let preview): .loaded(file: file, preview: preview)
        case .failed(let reason): .failed(reason)
        }
    }

    // MARK: Header

    /// Who the chat is with and what may be done there: its row of the chat
    /// list (a room or not, its name, joined, blocked), presence or the last
    /// seen, a room's members and our role, OMEMO, pins, the roster.
    func header(_ chat: ChatID) async -> ChatHeader {
        guard let api = try? env.api() else { return ChatHeader(title: chat.jid) }
        let entries = (try? await api.chatList(chat.account)) ?? []
        let entry = entries.first { ChatEntry.stripJoin($0.jid).lowercased() == chat.jid.lowercased() }
        var room = entry?.isRoom ?? false
        var bookmark: TackyTypes.Bookmark?
        if entry == nil, let bookmarks = try? await api.bookmarksGet(chat.account) {
            bookmark = bookmarks.first { $0.jid.lowercased() == chat.jid.lowercased() }
            room = bookmark != nil
        }
        if room { rooms.insert(chat) } else { rooms.remove(chat) }
        let isSelf = !room && (chat.jid == chat.account || entry?.selfChat == true)
        if isSelf { selves.insert(chat) }

        let roster = (try? await api.rosterGet(chat.account)) ?? []
        contacts[chat.account] = Set(roster.map { $0.jid.lowercased() })
        let name = entry?.name.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let fallback = roster.first { $0.jid.lowercased() == chat.jid.lowercased() }?.name ?? ""
        var header = ChatHeader(
            title: !name.isEmpty ? name : (!fallback.isEmpty ? fallback : (chat.jid.split(separator: "@").first.map(String.init) ?? chat.jid)),
            isRoom: room,
            isSelf: isSelf,
            callable: entry?.callable ?? !room
        )
        if entry?.nameUnvouched == true { header.address = chat.jid }
        // Ours and everyone's in one list, newest pin first; one pinned both ways is shown once.
        let own = ((try? await api.chatPinnedMessages(chat.account, jid: wire(chat))) ?? []).map { (key: $0.timestamp, at: $0.at, sharedID: String?.none) }
        let shared = ((try? await api.chatSharedPins(chat.account, jid: wire(chat))) ?? []).map { (key: $0.timestamp, at: $0.at, sharedID: Optional($0.messageId)) }
        var pins: [Int64: (at: Int64, sharedID: String?, own: Bool)] = [:]
        for pin in own + shared where pin.key != 0 {
            let was = pins[pin.key]
            pins[pin.key] = (max(was?.at ?? 0, pin.at), pin.sharedID ?? was?.sharedID, (was?.own ?? false) || pin.sharedID == nil)
        }
        header.pinned = pins.sorted { $0.value.at > $1.value.at }.map { key, pin in
            let preview = rows[chat]?[key].map { MessagePreview(MessageItem($0, me: chat.account, inRoom: room), inRoom: room) }
            return PinnedMessage(key: key, preview: preview ?? MessagePreview(text: String(localized: "Pinned message")), sharedID: pin.sharedID, own: pin.own)
        }

        if room {
            let occupants = (try? await api.mucOccupants(chat.account, jid: chat.jid)) ?? []
            let mine = (try? await api.mucMyNick(chat.account, jid: chat.jid)) ?? ""
            if !mine.isEmpty { nicks[chat] = mine }
            header.members = occupants.map { occupant in
                Occupant(
                    nick: occupant.nick, jid: occupant.jid.map { String($0.split(separator: "/", maxSplits: 1).first ?? "") },
                    rank: Occupant.Rank(role: occupant.role ?? "", affiliation: occupant.affiliation ?? ""),
                    presence: Presence(show: occupant.show ?? ""), isMe: occupant.nick == mine
                )
            }
            members[chat] = header.members
            header.status = .members(occupants.count)
            let state = entry?.roomState ?? bookmark?.roomState ?? ""
            if let exit = RoomExit(roomState: state, reason: entry?.roomReason ?? bookmark?.roomReason ?? "") {
                header.lock = .notJoined
                // What the room's events said beats the row's plain "idle".
                header.roomExit = exits[chat] ?? exit
            } else if occupants.first(where: { $0.nick == mine })?.role == "visitor" {
                header.lock = .readOnly
            }
            if header.lock == nil {
                header.subject = (try? await api.mucGetSubject(chat.account, jid: chat.jid)) ?? ""
            }
            // A call in the room, or one of its own started from it, that has anyone in it.
            let calls = (try? await api.backend.call(TackyWire.Groupcall.get(acc: chat.account, chat: chat.jid))) ?? []
            let ours = calls.filter { RoomAddress.sameChat($0.chat, chat.jid) || RoomAddress.sameChat($0.jid, chat.jid) }
            if let call = ours.first(where: { $0.phase != "ended" && $0.count >= 1 }) {
                header.roomCall = RoomCall(room: call.jid, count: call.count, joined: call.phase == "joining" || call.phase == "live")
            }
            if let status = try? await api.omemoRoomStatus(chat.account, jid: chat.jid) {
                header.encrypted = status.enabled
                header.keysToReview = status.enabled && status.attention > 0
            }
            if let readers = try? await api.backend.call(TackyWire.Message.readers(acc: chat.account, chat: wire(chat))) {
                header.readUpTo = readers.map(\.timestamp).max()
            }
        } else if !isSelf {
            if let presence = try? await api.presenceGet(chat.account, jid: chat.jid), presence.show != "unavailable" {
                header.status = .presence(Presence(show: presence.show))
            } else if let last = try? await api.rosterLastActivity(chat.account, jid: chat.jid), last.seconds > 0 {
                header.status = .lastSeen(Date().addingTimeInterval(-Double(last.seconds)))
            }
            // The XEP-0191 list's word, as anotherim-js reads it.
            let blocked = ((try? await api.blockingList(chat.account)) ?? []).contains { $0.lowercased() == chat.jid.lowercased() }
            if blocked { header.lock = .blocked }
            header.stranger = !blocked && chat.jid.contains("@") && !roster.contains { $0.jid.lowercased() == chat.jid.lowercased() }
            header.encrypted = (try? await api.omemoIsEnabled(chat.account, jid: chat.jid)) ?? false
            if header.encrypted, let rows = try? await api.omemoTrustList(chat.account, jid: chat.jid) {
                header.keysToReview = rows.contains { $0.active && (($0.pending.isEmpty && $0.trust == "undecided") || $0.trust == "compromised" || !$0.newFingerprint.isEmpty) }
                header.noDevices = !rows.contains(where: \.active)
            }
        }
        if header.encrypted { prepareKeys(chat, header: header) }
        if let support = try? await api.backend.call(TackyWire.Schedule.supported(acc: chat.account, chat: wire(chat))), support.supported {
            header.canSchedule = true
            header.scheduleLimit = support.maxAt > 0 ? Date(microseconds: support.maxAt) : nil
            header.scheduled = ((try? await api.backend.call(TackyWire.Schedule.list(acc: chat.account, chat: wire(chat)))) ?? []).count
        }
        if !isSelf {
            header.ephemeral = (try? await api.backend.call(TackyWire.Ephemeral.getTimer(acc: chat.account, jid: wire(chat)))) ?? 0
            header.canSetEphemeral = !room || (header.members.first(where: \.isMe).map { $0.rank <= .moderator } ?? false)
        }
        if let own = try? await api.backend.call(TackyWire.Message.ownRead(acc: chat.account, chat: wire(chat))), (own.unread ?? 0) > 0 {
            header.ownReadUpTo = own.timestamp
        }
        lastHeader[chat] = header
        return header
    }

    /// Keys fetched ahead of the first encrypted send, once per chat and
    /// session: the peer's, or a room's members' whose addresses it shows.
    private func prepareKeys(_ chat: ChatID, header: ChatHeader) {
        guard prepared.insert(chat).inserted, let api = try? env.api() else { return }
        let peers = header.isRoom ? header.members.filter { !$0.isMe }.compactMap(\.jid).prefix(20).map(\.self) : [chat.jid]
        Task {
            for peer in peers {
                _ = try? await api.backend.request(TackyWire.Omemo.prepareChat(acc: chat.account, jid: peer))
            }
        }
    }

    /// Read the header again and tell the open screen.
    func refreshHeader(_ chat: ChatID) async {
        guard headers[chat]?.isEmpty == false else { return }
        var header = await header(chat)
        // "New messages" stays where it was when the chat opened.
        header.ownReadUpTo = nil
        for continuation in (headers[chat] ?? [:]).values { continuation.yield(.header(header)) }
    }

    /// A burst of changes (presence, trust lists) is one read, told to every screen.
    private func scheduleHeaderRefresh(_ chat: ChatID) {
        pendingHeader[chat]?.cancel()
        pendingHeader[chat] = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            self?.pendingHeader[chat] = nil
            await self?.refreshHeader(chat)
        }
    }

    // MARK: Events

    func events(_ chat: ChatID) -> AsyncStream<ConversationEvent> {
        AsyncStream { continuation in
            let slot = UUID()
            headers[chat, default: [:]][slot] = continuation
            let task = Task { @MainActor [weak self] in
                guard let runtime = try? self?.env.xmppRuntime() else { return continuation.finish() }
                // Subscribed before the pull, so its `State` and anything meanwhile reach us.
                let stream = await runtime.events()
                await runtime.api.connPull(chat.account, event: "State")
                for await event in stream {
                    guard let self else { break }
                    guard event.account?.rawValue == chat.account else { continue }
                    let (out, rereadHeader) = self.translate(event.kind, chat: chat)
                    for item in out { continuation.yield(item) }
                    if rereadHeader { self.scheduleHeaderRefresh(chat) }
                }
                continuation.finish()
            }
            continuation.onTermination = { [weak self] _ in
                task.cancel()
                Task { @MainActor in self?.headers[chat]?[slot] = nil }
            }
        }
    }

    // swiftlint:disable:next cyclomatic_complexity
    private func translate(_ kind: XMPPEventKind, chat: ChatID) -> ([ConversationEvent], Bool) {
        func mine(_ jid: String) -> Bool { RoomAddress.sameChat(jid, chat.jid) }
        switch kind {
        case .connectionState(let state):
            let online = state.permitsOnlineActions
            return ([.online(online)], online)

        case .messageCatchupStarted(let jid) where jid.isEmpty ? !isRoom(chat) : mine(jid):
            return ([.catchUpStarted], false)

        case .messageCatchupDone(let jid, let count) where jid.isEmpty ? !isRoom(chat) : mine(jid):
            return ([.catchUpDone(stored: count, ofChat: !jid.isEmpty)], false)

        case .messageNew(let jid, let message) where mine(jid):
            return ([.new(item(message, chat: chat))], false)

        case .messageEdited(let jid, let message) where mine(jid):
            return ([.edited(item(message, chat: chat))], false)

        case .messageRemoved(let jid, let timestamp) where mine(jid):
            return ([.removed(timestamp)], false)

        case .messageDeleted(let jid, let ids) where mine(jid):
            return ([.deleted(ids)], false)

        case .messageStatus(let jid, let timestamp, let server, let remote, let failReason, _, let error, let leftOut) where mine(jid):
            let reason = [error, failReason].compactMap(\.self).first { !$0.isEmpty }
            let change = DeliveryChange(server: server, remote: remote, failReason: reason ?? (failReason == nil ? nil : ""), encryptFailed: failReason == "encrypt", leftOut: leftOut)
            return ([.delivery(timestamp, change)], false)

        case .messageReactions(let jid, let timestamp, let reactions) where mine(jid):
            return ([.reactions(timestamp, reactions.sorted { $0.key < $1.key }.map { Reaction(emoji: $0.key, reactors: $0.value.reactors, mine: $0.value.mine) })], false)

        case .messageConfirmed(let jid, let timestamp, let newTimestamp, let server) where mine(jid):
            return ([.confirmed(timestamp, newKey: newTimestamp, DeliveryChange(server: server))], false)

        case .messageRetracted(let jid, let timestamp, _, _) where mine(jid):
            return ([.retracted(timestamp)], false)

        case .messageTail(let jid, let timestamp) where mine(jid):
            return ([.tail(timestamp)], false)

        case .messageChatState(let jid, let state, let nick) where mine(jid):
            return ([.chatState(nick: nick.isEmpty ? nil : nick, state: state)], false)

        case .messageCleared(let jid) where jid.isEmpty || mine(jid):
            return ([.cleared], false)

        case .chatListItem(let entry) where mine(entry.jid):
            return ([], true)

        case .presenceChanged(let jid) where mine(jid), .chatPins(let jid) where mine(jid), .ephemeralTimer(let jid) where mine(jid), .scheduleChanged(let jid) where mine(jid):
            return ([], true)

        case .room(let event) where mine(event.room):
            return (roomEvent(event, chat: chat), true)

        case .groupCall(.startFailed(let jid, let reason)) where mine(jid):
            return ([.roomNotice(.callFailed(reason: reason))], true)

        case .blockingChanged, .omemoEnabled, .omemoTrustList, .omemoTrustChanged, .omemoFingerprintChanged, .rosterChanged, .room, .groupCall:
            return ([], true)

        default:
            return ([], false)
        }
    }

    /// What the open room's own events say beyond a header to read again:
    /// why we are out of it (kept for the header), and notices.
    private func roomEvent(_ event: RoomEvent, chat: ChatID) -> [ConversationEvent] {
        let me = nicks[chat] ?? ""
        switch event {
        case .joined:
            exits[chat] = nil

        case .left(_, _, true, let codes):
            if exits[chat] == nil { exits[chat] = RoomExit(codes: codes) }

        case .unavailable(_, let nick, let codes, _) where codes.contains(110) || (!me.isEmpty && nick == me):
            if exits[chat] == nil { exits[chat] = RoomExit(codes: codes) }

        case .kicked(_, let nick, let actor, let reason) where !me.isEmpty && nick == me:
            exits[chat] = .kicked(by: actor, reason: reason)

        case .banned(_, let nick, let actor, let reason) where !me.isEmpty && nick == me:
            exits[chat] = .banned(by: actor, reason: reason)

        case .destroyed(_, _, let reason):
            exits[chat] = .destroyed(reason: reason)

        case .error(_, let text) where lastHeader[chat]?.lock == .notJoined:
            // In the room, an error is a refused nick change or presence, not an exit.
            exits[chat] = .refused(RoomRefusal(text))

        case .decline(_, let from, let reason):
            return [.roomNotice(.declined(who: from, reason: reason))]

        default:
            break
        }
        return []
    }
}

extension StickerPack {
    init(_ wire: TackyTypes.StickerPack) {
        self.init(
            id: wire.id, name: wire.name, summary: wire.summary ?? "",
            stickers: wire.stickers.map { Sticker(id: $0.id, name: $0.name ?? "", url: ($0.url ?? "").isEmpty ? nil : URL(string: $0.url ?? "")) },
            held: wire.held ?? true, uri: wire.uri ?? ""
        )
    }
}
