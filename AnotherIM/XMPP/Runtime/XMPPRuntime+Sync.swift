import Foundation

// The account's sync store as the runtime keeps it (TackySync.swift):
// `sync <Changed>` goes into the copy in the backend's order, before any
// screen hears the frame, and the drafts, pins and folders the store holds
// are told as the kinds the screens knew from libtacky 1.2 (`chats
// <Draft>`, `<PinnedMessages>`, `tags <Changed>`). A whole read of an
// account's store (when it is first ready, and at `sync <Synced>`) runs
// off this actor and tells what it changed the same way.

extension XMPPRuntime {
    /// Keep the frame's part of the store, put the stored draft on a chat
    /// row, and answer the events the change makes.
    func takeSync(_ event: inout XMPPEvent) -> [XMPPEvent] {
        guard let account = event.account else {
            if case .storageDestroyed = event.kind { api.sync.reset() }
            return []
        }
        let acc = account.rawValue
        switch event.kind {
        case .syncChanged(let key, let remote):
            let args = event.raw.args
            guard args["ns"].stringValue == TackyAPI.syncShared, !key.isEmpty else { return [] }
            let value = args["deleted"].boolValue ? nil : TackySyncCache.Value(value: args["value"].stringValue, ts: args["ts"].int64Value)
            api.sync.take(acc, key, value)
            return derivedEvents(account, keys: [key], remote: remote, raw: event.raw)

        case .chatListItem(let entry):
            let withDraft = api.withStoredDraft(acc, entry)
            if withDraft != entry {
                event = XMPPEvent(account: account, kind: .chatListItem(withDraft), raw: event.raw)
            }

        case .chatListMoved(let from, let to):
            moveDraft(acc, from: from, to: to)
            moveHiddenNick(acc, from: from, to: to)

        case .syncSynced:
            loadSync(account, inStep: true)

        case .connectionState(.ready):
            if !api.sync.isLoaded(acc) { loadSync(account) }

        case .accountRemoved:
            let kept = api.sync.forget(acc)
            let wasApart = api.sync.setFoldersApart(acc, nil)
            let api = api
            Task {
                if let kept { await api.settingSet(TackyAPI.foldersSetting, value: kept) }
                if wasApart { await api.keepFoldersApart() }
            }
            return api.sync.hasReadFolders ? [foldersEvent(event.raw)] : []

        default:
            break
        }
        return []
    }

    /// The events a change of these keys makes: another device's draft for
    /// the open chat, every draft for the chat list's row, a chat's pins
    /// read again, a room's hidden people, the folders.
    func derivedEvents(_ account: BareJID, keys: Set<String>, remote: Bool, raw: TackyEvent) -> [XMPPEvent] {
        let acc = account.rawValue
        var out: [XMPPEvent] = []
        var folders = false
        for key in keys.sorted() {
            if key.hasPrefix(TackyAPI.draftPrefix) {
                let chat = String(key.dropFirst(TackyAPI.draftPrefix.count))
                guard !chat.isEmpty, !api.sync.isSecret(acc, chat: chat) else { continue }
                let stored = api.sync.value(acc, key)
                let text = stored.map { TackyAPI.draftText($0.value) } ?? ""
                let stamp = stored.map { String($0.ts) } ?? "0"
                out.append(XMPPEvent(account: account, kind: .draftStored(jid: chat, text: text, stamp: stamp), raw: raw))
                if remote {
                    out.append(XMPPEvent(account: account, kind: .draft(jid: chat, text: text, stamp: stamp), raw: raw))
                }
            } else if key.hasPrefix(TackyAPI.pinsPrefix) {
                let chat = String(key.dropFirst(TackyAPI.pinsPrefix.count))
                guard !chat.isEmpty else { continue }
                out.append(XMPPEvent(account: account, kind: .pinnedMessages(TackyTypes.ChatsPinnedMessagesEvent(acc: acc, jid: chat, pins: nil)), raw: raw))
            } else if key.hasPrefix(TackyAPI.hidePrefix) {
                let room = key.dropFirst(TackyAPI.hidePrefix.count).split(separator: "/", maxSplits: 1).first.map(String.init) ?? ""
                guard !room.isEmpty else { continue }
                out.append(XMPPEvent(account: account, kind: .hiddenSenders(room: room), raw: raw))
            } else if key == TackyAPI.workspacesKey {
                folders = true
            }
        }
        if folders {
            if remote {
                let api = api
                Task { await api.settleFolders() }
            }
            if api.sync.hasReadFolders {
                out.append(foldersEvent(raw))
            } else {
                // which accounts are kept apart is not known yet
                Task {
                    try? await api.readFolders()
                    publish(foldersEvent(raw))
                }
            }
        }
        return out
    }

    private func foldersEvent(_ raw: TackyEvent) -> XMPPEvent {
        let active = api.sync.activeFolder ?? "all"
        let tags = TackyAPI.builtinTags + TackyAPI.workspaceTags(api.sync.folders)
        return XMPPEvent(account: nil, kind: .tagsChanged(TackyTypes.TagsChangedEvent(active: active, tags: tags)), raw: raw)
    }

    func setFoldersSync(_ account: BareJID, on isOn: Bool) async throws {
        defer { publish(foldersEvent(TackyEvent(module: "sync", name: "Folders", args: .object(["acc": .string(account.rawValue)])))) }
        try await api.setFoldersSync(account.rawValue, on: isOn)
    }

    /// The folders of this device that would be left behind by an account signed out now. None unless it is online:
    /// what was not sent yet would be lost with it.
    func foldersOnly(of account: BareJID) async -> Int {
        guard state(for: account).permitsOnlineActions, (try? await api.readFolders()) != nil else { return 0 }
        for other in (try? await api.accountList()) ?? [] { await api.syncEnsureLoaded(other) }
        return api.sync.foldersOnly(of: account.rawValue).count
    }

    /// Read the account's store whole, off this actor; what changed is told.
    private func loadSync(_ account: BareJID, inStep: Bool = false) {
        let api = api
        Task { [weak self] in
            try? await api.readFolders()
            guard let keys = await api.syncLoad(account.rawValue) else { return }
            if inStep { api.sync.noteInStep(account.rawValue) }
            if !keys.isEmpty { await self?.tellLoaded(account, keys: keys) }
            if inStep { await api.settleFolders() }
        }
    }

    private func tellLoaded(_ account: BareJID, keys: Set<String>) {
        let raw = TackyEvent(module: "sync", name: "Read", args: .object(["acc": .string(account.rawValue)]))
        for event in derivedEvents(account, keys: keys, remote: true, raw: raw) {
            publish(event)
        }
    }

    /// A chat that is another JID now takes its draft along, unless the new
    /// one holds a draft of its own (anotherim-js `Drafts.move`).
    private func moveDraft(_ acc: String, from: String, to: String) {
        guard !from.isEmpty, !to.isEmpty, from != to,
              let draft = api.sync.value(acc, TackyAPI.draftPrefix + from),
              api.sync.value(acc, TackyAPI.draftPrefix + to) == nil else { return }
        let api = api
        Task {
            try? await api.syncSet(acc, key: TackyAPI.draftPrefix + to, value: draft.value)
            try? await api.syncDelete(acc, key: TackyAPI.draftPrefix + from)
        }
    }

    /// A room's private chat that moved with its occupant's new nick: their hiding keeps the new nick, so where they
    /// are not in the room the chat still reads blocked by it (PrivateChatBlock)
    private func moveHiddenNick(_ acc: String, from: String, to: String) {
        let room = RoomAddress.room(from)
        guard let old = RoomAddress.nick(ofOccupant: from),
              let new = RoomAddress.nick(ofOccupant: to),
              old != new, RoomAddress.room(to) == room,
              !api.sync.entries(acc, prefix: ChatHiddenSenders.prefix(room)).isEmpty
        else { return }
        let api = api
        Task {
            let occupant = try? await api.mucOccupants(acc, jid: room).first { $0.nick == new }
            let person = PrivateChatBlock.person(nick: old, occupant: occupant)
            let hidden = api.sync.entries(acc, prefix: ChatHiddenSenders.prefix(room))
            for entry in PrivateChatBlock.named(hidden, chat: from, person: person)
            where ChatHiddenSenders.nick(ofValue: entry.value.value) != new {
                try? await api.syncSet(acc, key: entry.key, value: ChatHiddenSenders.value(entry.value.value, nick: new))
            }
        }
    }
}
