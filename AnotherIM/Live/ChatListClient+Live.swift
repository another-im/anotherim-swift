import AnotherModels

extension ChatListClient {
    /// Every enabled account's `chatlist`, followed by its events; the
    /// backend sends a row again on a draft, a mute, presence or a message.
    @MainActor
    // swiftlint:disable:next function_body_length
    static func live(_ env: AppEnvironment) -> ChatListClient {
        func api() throws -> TackyAPI { try env.api() }
        // Blocked is the XEP-0191 list's word, as anotherim-js reads it, not the row's.
        let blocking = BlockedLists()
        // The contact requests are New Chat's, shown on the list too.
        let compose = ComposeClient.live(env)

        func rows(_ account: String) async throws -> [ChatSummary] {
            let entries = try await api().chatList(account)
            if let bare = try? BareJID(account) { env.noteMutes(account: bare, entries: entries) }
            blocking.lists[account] = Set(((try? await api().blockingList(account)) ?? []).map { $0.lowercased() })
            return entries.filter(RoomPresentation.isListed).map { blocking.mark(ChatSummary($0, account: account)) }
        }

        return ChatListClient(
            load: {
                var all: [ChatSummary] = []
                for account in try await env.reloadAccounts() where account.enabled {
                    all += try await rows(account.bareJID.rawValue)
                }
                return all
            },
            changes: {
                AsyncStream { continuation in
                    let task = Task { @MainActor in
                        guard let runtime = try? env.xmppRuntime() else { return continuation.finish() }
                        for await event in await runtime.events() {
                            guard let account = event.account?.rawValue else { continue }
                            if case .blockingChanged(let list) = event.kind { blocking.lists[account] = Set(list.map { $0.lowercased() }) }
                            guard var change = Self.change(event.kind, account: account) else { continue }
                            if case .upsert(let row) = change { change = .upsert(blocking.mark(row)) }
                            continuation.yield(change)
                        }
                        continuation.finish()
                    }
                    continuation.onTermination = { _ in task.cancel() }
                }
            },
            markRead: { chat in
                guard let api = try? api(), let stamp = chat.lastKey else { return }
                await api.messageMarkOwnRead(chat.id.account, chat: chat.wireJID, timestamp: stamp)
                await api.messageMarkDisplayed(chat.id.account, chat: chat.wireJID, timestamp: stamp)
            },
            setPinned: { chat, pinned in
                guard let api = try? api() else { return }
                if pinned { await api.chatPin(chat.id.account, jid: chat.wireJID) } else { await api.chatUnpin(chat.id.account, jid: chat.wireJID) }
            },
            mute: { chat, duration in
                await (try? api())?.chatMute(chat.id.account, jid: chat.wireJID, untilSeconds: duration.seconds)
            },
            setNotify: { chat, level in
                guard let api = try? api() else { return }
                switch level {
                case .all where chat.isRoom: await api.notifySet(chat.id.account, chat: chat.wireJID, muted: false)
                case .none: await api.chatMute(chat.id.account, jid: chat.wireJID, untilSeconds: nil)
                default: await api.chatUnmute(chat.id.account, jid: chat.wireJID)
                }
            },
            close: { chat in await (try? api())?.chatClose(chat.id.account, jid: chat.wireJID) },
            leave: { chat in
                guard let api = try? api() else { return }
                await api.bookmarksLeave(chat.id.account, jid: chat.id.jid)
                await api.chatClose(chat.id.account, jid: chat.wireJID)
                if (try? await api.mucsubSubscribed(chat.id.account, jid: chat.id.jid)) == true {
                    try? await api.mucsubUnsubscribe(chat.id.account, jid: chat.id.jid)
                }
            },
            acceptInvitation: { chat in
                do {
                    let api = try api()
                    if let stamp = chat.lastKey {
                        try await api.mucAcceptInvite(chat.id.account, chat: chat.wireJID, timestamp: stamp)
                    } else {
                        await api.bookmarksJoin(chat.id.account, jid: chat.id.jid)
                    }
                } catch {
                    throw XMPPError.from(error)
                }
            },
            declineInvitation: { chat in
                do {
                    let api = try api()
                    if let stamp = chat.lastKey {
                        try await api.mucDeclineInvite(chat.id.account, chat: chat.wireJID, timestamp: stamp)
                    } else {
                        await api.chatClose(chat.id.account, jid: chat.wireJID)
                    }
                } catch {
                    throw XMPPError.from(error)
                }
            },
            setBlocked: { chat, blocked in
                do {
                    let api = try api()
                    if blocked { try await api.block(chat.id.account, jids: [chat.id.jid]) } else { try await api.unblock(chat.id.account, jids: [chat.id.jid]) }
                } catch {
                    throw XMPPError.from(error)
                }
            },
            roster: {
                guard let api = try? api(), let accounts = try? await env.reloadAccounts() else { return [] }
                var hits: [ContactHit] = []
                for account in accounts where account.enabled {
                    let acc = account.bareJID.rawValue
                    for item in (try? await api.rosterGet(acc)) ?? [] {
                        hits.append(ContactHit(id: ChatID(account: acc, jid: item.jid), name: item.name))
                    }
                }
                return hits
            },
            searchMessages: { account, query, after in
                let tag = "anotherim/chatlist/search"
                do {
                    let api = try api()
                    // A new search drops the one before, as anotherim-js's does.
                    if after == nil { await api.messageCancel(account, tag: tag) }
                    let page = try await api.messageSearch(account, chat: nil, query: query, tag: tag, before: after?.key, beforeChatJID: after?.chat)
                    let hits = zip(page.messages, page.chatJIDs).map { wire, chat in
                        let inRoom = chat.hasSuffix("?join")
                        return MessageHit(
                            chat: ChatID(account: account, jid: ChatEntry.stripJoin(chat)),
                            key: wire.timestamp,
                            isRoom: inRoom,
                            preview: MessagePreview(MessageItem(wire, me: account, inRoom: inRoom), inRoom: inRoom)
                        )
                    }
                    let more = !page.complete && page.last != 0
                    return MessageHitPage(hits: hits, next: more ? MessageHitPage.Cursor(key: page.last, chat: page.lastChatJID) : nil)
                } catch {
                    throw XMPPError.from(error)
                }
            },
            requests: compose.requests,
            requestChanges: compose.requestChanges,
            tags: {
                let wire = (try? await env.api().backend.call(TackyWire.Tags.list())) ?? []
                return wire.filter { !$0.builtin }.map { tag in
                    var filter = TagFilter()
                    filter.accounts = tag.filter.accounts ?? []
                    filter.chats = tag.filter.chats ?? []
                    filter.exclude = tag.filter.exclude ?? []
                    filter.groups = tag.filter.groups ?? []
                    filter.jid = tag.filter.jid ?? ""
                    filter.kind = tag.filter.kind ?? ""
                    filter.unread = tag.filter.unread
                    filter.muted = tag.filter.muted
                    return ChatTag(id: tag.id, name: tag.name, filter: filter)
                }
            },
            tagChanges: {
                AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
                    let task = Task { @MainActor in
                        guard let runtime = try? env.xmppRuntime() else { return continuation.finish() }
                        for await event in await runtime.events() {
                            if case .tagsChanged = event.kind { continuation.yield() }
                        }
                        continuation.finish()
                    }
                    continuation.onTermination = { _ in task.cancel() }
                }
            },
            saveTag: { tag in
                // The filter whole, its empty keys left out (the backend refuses none of them).
                var filter = TackyArgs()
                let f = tag.filter
                for (key, list) in [("accounts", f.accounts), ("chats", f.chats), ("exclude", f.exclude), ("groups", f.groups)] where !list.isEmpty {
                    filter[key] = .array(list.map(JSONValue.string))
                }
                if !f.jid.isEmpty { filter["jid"] = .string(f.jid) }
                if !f.kind.isEmpty { filter["kind"] = .string(f.kind) }
                if let unread = f.unread { filter["unread"] = .bool(unread) }
                if let muted = f.muted { filter["muted"] = .bool(muted) }
                do {
                    _ = try await env.api().backend.call(TackyWire.Tags.set(filter: filter, name: tag.name, id: tag.id.isEmpty ? nil : tag.id))
                } catch {
                    throw XMPPError.from(error)
                }
            },
            removeTag: { id in
                do { _ = try await env.api().backend.request(TackyWire.Tags.remove(id: id)) } catch { throw XMPPError.from(error) }
            },
            movePinned: { chat, place in
                // Every pinned row comes back as an `Item` with its new place.
                await (try? api())?.backend.tell(TackyWire.Chatlist.move(acc: chat.id.account, jid: chat.wireJID, place: place))
            }
        )
    }

    /// An event as a change of the list; nil when it changes nothing there.
    private static func change(_ kind: XMPPEventKind, account: String) -> ChatListChange? {
        switch kind {
        case .chatListItem(let entry):
            guard RoomPresentation.isListed(entry) else {
                return .remove(ChatID(account: account, jid: entry.bareJID))
            }
            return .upsert(ChatSummary(entry, account: account))

        case .chatListRemove(let jid):
            return .remove(ChatID(account: account, jid: ChatEntry.stripJoin(jid)))

        // A row does not come again when its peer is blocked or unblocked.
        case .chatListChanged, .messageCleared, .connectionState(.ready), .blockingChanged:
            return .reload(account: account)

        case .messageChatState(let jid, let state, let nick):
            return .chatState(ChatID(account: account, jid: ChatEntry.stripJoin(jid)), nick: nick.isEmpty ? nil : nick, state: state)

        case .messageNew(let jid, let message) where !message.isOutgoing:
            return .messageFrom(ChatID(account: account, jid: ChatEntry.stripJoin(jid)), nick: message.nick.isEmpty ? nil : message.nick)

        case .messageCatchupStarted(let jid) where jid.isEmpty:
            return .synchronizing(true)

        case .messageCatchupDone(let jid, _) where jid.isEmpty:
            return .synchronizing(false)

        default:
            return nil
        }
    }
}

/// Each account's blocked addresses, from `blocking list` and `<Changed>`.
@MainActor
private final class BlockedLists {
    var lists: [String: Set<String>] = [:]

    func mark(_ row: ChatSummary) -> ChatSummary {
        guard !row.isRoom else { return row }
        var row = row
        row.blocked = lists[row.id.account]?.contains(row.id.jid.lowercased()) ?? false
        return row
    }
}
