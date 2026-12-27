import Foundation
import Synchronization

// The account's sync store (libtacky 1.3, module `sync`,
// docs/protocol/sync-0.md): key/value entries sealed to the account's own
// devices, merged per key by libtacky, whose values libtacky never reads.
// Since 1.3.0 the drafts, the account's own pinned messages and the
// workspaces (1.2's tags) are the host's, kept there under the well-known
// `shared` keys (sync-0.md §7.1):
//
//   draft/<chat>   {"text": "…"}
//   pins/<chat>    [{"id": "…", "at": seconds, "also": ["…"]}, …] in pin order
//   workspaces     {"workspaces": [{"id", "name", "filter", "ts"}], …}
//
// This file keeps a copy of each account's `shared` namespace
// (`TackySyncCache`), read whole by pages when an account is ready and
// again at `sync <Synced>`, then kept by `sync <Changed>` (XMPPRuntime
// feeds it in the backend's order), and puts the API the screens had over
// libtacky 1.2 (`chats draft`, `pin_message`, `pinned_messages`, `tags
// list`) back on top of it, as anotherim-js does (state/sync.ts,
// draft-sync.ts, pins.ts, tags.ts). The cache is read under a lock, never
// on the main actor's account: the values are short JSON texts.

/// The `shared` namespace of every account, as this device holds it.
final class TackySyncCache: Sendable {
    struct Value: Equatable, Sendable {
        let value: String
        /// The entry's stamp on libtacky's hybrid clock, microseconds; 0 for a write not answered yet.
        let ts: Int64
    }

    private struct State {
        var data: [String: [String: Value]] = [:]
        var loaded: Set<String> = []
        /// Every change taken here takes the next number; acc -> key -> its last change's.
        var seq = 0
        var changedAt: [String: [String: Int]] = [:]
        /// The newest read begun per account: an older one's answer is dropped.
        var reads: [String: Int] = [:]
        var readCount = 0
        /// Chats whose draft and pins never go to the store (OTR, MTProto), by account.
        var secret: [String: Set<String>] = [:]
        /// This device's active folder, once read or chosen (`nil`: not read yet).
        var activeFolder: String?
        /// This device's copy of the folders; `nil` until it made or changed one.
        var folders: TackyWorkspaces?
        var hasReadFolders = false
        /// The accounts whose folders and this device's stay apart, by lowercased address; one not named here syncs them.
        var foldersApart: [String: FoldersApart] = [:]
        /// Accounts being signed out whose own folders go from this device with them.
        var leavingWithFolders: Set<String> = []
        /// Accounts read again after a `sync <Synced>`: before it a value written whole may undo another device's.
        var inStep: Set<String> = []
    }

    private let state = Mutex(State())

    init() {}

    func value(_ acc: String, _ key: String) -> Value? {
        state.withLock { $0.data[acc]?[key] }
    }

    /// The entries under `prefix`, keys whole.
    func entries(_ acc: String, prefix: String) -> [(key: String, value: Value)] {
        state.withLock { state in
            (state.data[acc] ?? [:]).filter { $0.key.hasPrefix(prefix) }.map { ($0.key, $0.value) }
        }
    }

    func isLoaded(_ acc: String) -> Bool {
        state.withLock { $0.loaded.contains(acc) }
    }

    /// A change told by `sync <Changed>` or written here: `nil` deletes.
    /// Answers whether the cache holds something else now.
    @discardableResult
    func take(_ acc: String, _ key: String, _ value: Value?) -> Bool {
        state.withLock { state in
            state.seq += 1
            state.changedAt[acc, default: [:]][key] = state.seq
            let before = state.data[acc]?[key]
            state.data[acc, default: [:]][key] = value
            return before?.value != value?.value
        }
    }

    /// A whole read begins: its number, and the change count it starts at.
    func beginRead(_ acc: String) -> (read: Int, seq: Int) {
        state.withLock { state in
            state.readCount += 1
            state.reads[acc] = state.readCount
            return (state.readCount, state.seq)
        }
    }

    /// The account's first read begins, unless it was read or a read is out: asked and begun in one step, as two may
    /// come at once.
    func beginFirstRead(_ acc: String) -> (read: Int, seq: Int)? {
        state.withLock { state in
            guard !state.loaded.contains(acc), state.reads[acc] == nil else { return nil }
            state.readCount += 1
            state.reads[acc] = state.readCount
            return (state.readCount, state.seq)
        }
    }

    /// A whole read is out.
    func isReading(_ acc: String) -> Bool {
        state.withLock { $0.reads[acc] != nil }
    }

    /// A whole read got no answer.
    func failRead(_ acc: String, read: Int) {
        state.withLock { state in
            if state.reads[acc] == read { state.reads[acc] = nil }
        }
    }

    /// A whole read's answer: taken when it is the newest read of the
    /// account, every key changed since the read began kept as it is.
    /// Answers the keys whose value changed, `nil` for a stale read.
    func finishRead(_ acc: String, read: Int, startedAt seq: Int, entries: [String: Value]) -> Set<String>? {
        state.withLock { state in
            guard state.reads[acc] == read else { return nil }
            state.reads[acc] = nil
            let old = state.data[acc] ?? [:]
            let changed = state.changedAt[acc] ?? [:]
            var next = entries
            for (key, at) in changed where at > seq {
                next[key] = old[key]
            }
            state.data[acc] = next
            state.loaded.insert(acc)
            var keys = Set<String>()
            for key in Set(old.keys).union(next.keys) where old[key]?.value != next[key]?.value {
                keys.insert(key)
            }
            return keys
        }
    }

    /// The account went: everything of it. Answers this device's copy of the folders when some went along.
    func forget(_ acc: String) -> String? {
        state.withLock { state in
            let going = state.leavingWithFolders.remove(acc) == nil ? [] : Self.foldersOnly(of: acc, state)
            state.data[acc] = nil
            state.loaded.remove(acc)
            state.changedAt[acc] = nil
            state.reads[acc] = nil
            state.secret[acc] = nil
            state.inStep.remove(acc)
            guard !going.isEmpty else { return nil }
            state.folders?.drop(going)
            return state.folders?.kept
        }
    }

    /// Everything: the backend was restarted or its store destroyed.
    func reset() {
        state.withLock { $0 = State() }
    }

    /// This device's active folder as last read or chosen; `nil` before either.
    var activeFolder: String? {
        get { state.withLock { $0.activeFolder } }
        set { state.withLock { $0.activeFolder = newValue } }
    }

    // MARK: The folders

    /// This device's copy with that of every account that syncs them merged in.
    var folders: TackyWorkspaces {
        state.withLock { Self.folders($0) }
    }

    private static func folders(_ state: State) -> TackyWorkspaces {
        state.data.keys.sorted()
            .filter { state.foldersApart[$0.lowercased()] == nil }
            .compactMap { state.data[$0]?[TackyAPI.workspacesKey].flatMap { TackyWorkspaces($0.value) } }
            .reduce(state.folders ?? TackyWorkspaces()) { $0.merged(with: $1) }
    }

    var hasReadFolders: Bool {
        state.withLock { $0.hasReadFolders }
    }

    var hasOwnFolders: Bool {
        state.withLock { $0.folders != nil }
    }

    func takeReadFolders(_ kept: TackyWorkspaces?, apart: [String: FoldersApart]) {
        state.withLock { state in
            guard !state.hasReadFolders else { return }
            state.hasReadFolders = true
            state.folders = kept
            state.foldersApart = apart
        }
    }

    /// A change of the folders, kept as this device's copy; one that throws changes nothing. Answers the copy's text.
    func changeFolders<Answer: Sendable>(_ change: @Sendable (inout TackyWorkspaces) throws -> Answer) throws -> (answer: Answer, kept: String) {
        try state.withLock { state in
            var list = Self.folders(state)
            let answer = try change(&list)
            state.folders = list
            return (answer, list.kept)
        }
    }

    /// The accounts' copies taken into this device's; its text when that changed it.
    func settleFolders() -> String? {
        state.withLock { state in
            let list = Self.folders(state)
            guard list != state.folders else { return nil }
            state.folders = list
            return list.kept
        }
    }

    func foldersApart(_ acc: String) -> FoldersApart? {
        state.withLock { $0.foldersApart[acc.lowercased()] }
    }

    var allFoldersApart: [String: FoldersApart] {
        state.withLock { $0.foldersApart }
    }

    /// Answers whether that changed it.
    func setFoldersApart(_ acc: String, _ apart: FoldersApart?) -> Bool {
        state.withLock { state in
            defer { state.foldersApart[acc.lowercased()] = apart }
            return state.foldersApart[acc.lowercased()] != apart
        }
    }

    func leaveWithFolders(_ acc: String) {
        state.withLock { _ = $0.leavingWithFolders.insert(acc) }
    }

    /// The folders of this device's copy that only this account's store holds too, as new as here.
    func foldersOnly(of acc: String) -> Set<String> {
        state.withLock { Self.foldersOnly(of: acc, $0) }
    }

    private static func foldersOnly(of acc: String, _ state: State) -> Set<String> {
        func syncs(_ acc: String) -> Bool { state.foldersApart[acc.lowercased()] == nil }
        func records(_ acc: String) -> [TackyWorkspaces.Record] {
            state.data[acc]?[TackyAPI.workspacesKey].flatMap { TackyWorkspaces($0.value) }?.records ?? []
        }
        // a write not answered yet has no stamp
        guard syncs(acc), state.inStep.contains(acc), state.data[acc]?[TackyAPI.workspacesKey]?.ts != 0 else { return [] }
        let stamps = Dictionary(records(acc).map { ($0.id, $0.ts) }, uniquingKeysWith: max)
        let elsewhere = Set(state.data.keys.filter { $0 != acc && syncs($0) }.flatMap(records).map(\.id))
        let own = state.folders?.records ?? []
        return Set(own.filter { !$0.isPlainDefault && !elsewhere.contains($0.id) && (stamps[$0.id] ?? -1) >= $0.ts }.map(\.id))
    }

    var inStep: [String] {
        state.withLock { $0.inStep.sorted() }
    }

    func noteInStep(_ acc: String) {
        state.withLock { state in
            if state.loaded.contains(acc) { state.inStep.insert(acc) }
        }
    }

    /// A secret chat (OTR, MTProto) seen in the chat list.
    func noteSecret(_ acc: String, chat: String) {
        state.withLock { _ = $0.secret[acc, default: []].insert(chat) }
    }

    /// Whether a chat's draft and pins stay off the store: a secret chat
    /// (the chat list's row said `secret` or `mtproto`, or its address is an
    /// MTProto chat's). An OTR chat's full JID looks like a room's private
    /// chat, so only its row tells it.
    func isSecret(_ acc: String, chat: String) -> Bool {
        if chat.contains("+e2e-") { return true }
        return state.withLock { $0.secret[acc]?.contains(chat) ?? false }
    }
}

// MARK: - The store on the wire

extension TackyAPI {
    /// The namespace every client of the user reads and writes (sync-0.md §7.1).
    static let syncShared = "shared"
    static let draftPrefix = "draft/"
    static let pinsPrefix = "pins/"
    static let workspacesKey = "workspaces"
    /// `hide/<room>/occ:<id>`, `…/jid:<bare>`, `…/nick:<nick>` {"nick", "at"} (anotherim-js state/hidden-senders.ts)
    static let hidePrefix = "hide/"
    /// A page of the store is local and answers at once; one that does not
    /// (a locked store, a dead backend) is not waited for as long as a
    /// network request is: a pin read waits on it.
    static let syncReadTimeout: Duration = .seconds(10)

    /// Read `acc`'s `shared` entries whole, page by page, into the cache.
    /// Answers the keys that changed, `nil` when the store could not be
    /// read (locked, the account gone) or a newer read overtook this one.
    @discardableResult
    func syncLoad(_ acc: String) async -> Set<String>? {
        await syncRead(acc, begun: sync.beginRead(acc))
    }

    private func syncRead(_ acc: String, begun: (read: Int, seq: Int)) async -> Set<String>? {
        var got: [String: TackySyncCache.Value] = [:]
        var after: String?
        do {
            // 64 pages of 500 is past the store's 4096 entries.
            for _ in 0..<64 {
                let page = try await backend.call(TackyWire.Sync.list(acc: acc, ns: Self.syncShared, after: after, max: 500), timeout: Self.syncReadTimeout)
                for entry in page.entries where entry.exists && entry.deleted != true {
                    got[entry.key] = TackySyncCache.Value(value: entry.value ?? "", ts: entry.ts ?? 0)
                }
                guard page.more, let last = page.last, !last.isEmpty else { break }
                after = last
            }
        } catch {
            sync.failRead(acc, read: begun.read)
            return nil
        }
        return sync.finishRead(acc, read: begun.read, startedAt: begun.seq, entries: got)
    }

    /// The cache read once for `acc`, reading it now when it was not. A read already out is waited for, not doubled:
    /// the older of two is dropped, and its caller went on with an empty store.
    func syncEnsureLoaded(_ acc: String) async {
        if let begun = sync.beginFirstRead(acc) { _ = await syncRead(acc, begun: begun) }
        while !sync.isLoaded(acc), sync.isReading(acc), !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    /// Write a key: kept here at once, then sent; the answer's stamp is kept.
    func syncSet(_ acc: String, key: String, value: String) async throws {
        let before = sync.value(acc, key)
        sync.take(acc, key, TackySyncCache.Value(value: value, ts: 0))
        let entry: TackyTypes.SyncEntry
        do {
            entry = try await backend.call(TackyWire.Sync.set(acc: acc, key: key, ns: Self.syncShared, value: value))
        } catch {
            // Refused (the store full, a bad value): nothing changed there,
            // so nothing does here, unless a newer value came meanwhile.
            if sync.value(acc, key)?.value == value { sync.take(acc, key, before) }
            throw error
        }
        // A newer write of the same key may have been taken meanwhile.
        if sync.value(acc, key)?.value == value {
            sync.take(acc, key, TackySyncCache.Value(value: value, ts: entry.ts ?? 0))
        }
    }

    /// Delete a key: gone here at once, a tombstone for the other devices.
    func syncDelete(_ acc: String, key: String) async throws {
        let before = sync.value(acc, key)
        sync.take(acc, key, nil)
        do {
            _ = try await backend.request(TackyWire.Sync.delete(acc: acc, key: key, ns: Self.syncShared))
        } catch {
            if sync.value(acc, key) == nil, let before { sync.take(acc, key, before) }
            throw error
        }
    }
}

// MARK: - Drafts

extension TackyAPI {
    /// The chat's draft as the store holds it: the text and its stamp
    /// (microseconds, as text, what `DraftSync.incoming` reads).
    func storedDraft(_ acc: String, chat: String) -> (text: String, stamp: String)? {
        guard !sync.isSecret(acc, chat: chat), let entry = sync.value(acc, Self.draftPrefix + chat) else { return nil }
        let text = Self.draftText(entry.value)
        return text.isEmpty ? nil : (text, String(entry.ts))
    }

    /// `{"text": …}` as a draft's words; anything else as none.
    static func draftText(_ value: String) -> String {
        guard let parsed = try? JSONValue.parse(value) else { return "" }
        return parsed["text"].stringValue
    }

    /// A chat row with the draft the store holds for it (1.2's row carried it).
    func withStoredDraft(_ acc: String, _ entry: ChatEntry) -> ChatEntry {
        if entry.kind == "secret" || entry.kind == "mtproto" {
            sync.noteSecret(acc, chat: entry.jid)
            return entry
        }
        guard let draft = storedDraft(acc, chat: entry.jid) else { return entry }
        return entry.withDraft(draft.text, stamp: draft.stamp)
    }
}

// MARK: - The account's own pinned messages

/// One stored pin (`pins/<chat>`): the id every device finds the message
/// by, when it was pinned (seconds), and the message's other ids.
struct TackyStoredPin: Equatable, Sendable {
    var id: String
    var at: Int64
    var also: [String]

    var ids: [String] {
        [id] + also.filter { $0 != id }
    }

    static func list(_ value: String) -> [TackyStoredPin] {
        guard let parsed = try? JSONValue.parse(value) else { return [] }
        return parsed.arrayValue.compactMap { item in
            let id = item["id"].stringValue
            guard !id.isEmpty else { return nil }
            return TackyStoredPin(id: id, at: item["at"].int64Value, also: item["also"].stringArray)
        }
    }

    static func value(_ pins: [TackyStoredPin]) -> String {
        JSONValue.array(pins.map { pin in
            var fields: [String: JSONValue] = ["id": .string(pin.id), "at": .number(Double(pin.at))]
            if !pin.also.isEmpty { fields["also"] = .array(pin.also.map(JSONValue.string)) }
            return .object(fields)
        }).serialized()
    }

    /// The ids every device of the account finds `message` of `chat` by,
    /// the first the pin's `id`: in a room the room's stanza-id, else our
    /// own id (an occupant chooses its origin-id); elsewhere the stanza-id,
    /// the origin-id and our own id (anotherim-js pins.ts `pinIds`).
    static func ids(of message: TackyMessage, chat: String) -> [String] {
        var ids: [String] = []
        func add(_ id: String) {
            if !id.isEmpty, !ids.contains(id) { ids.append(id) }
        }
        if chat.hasSuffix("?join") {
            add(message.serverID)
            if ids.isEmpty { add(message.ownID) }
            return ids
        }
        add(message.serverID)
        add(message.originID)
        add(message.ownID)
        return ids
    }
}

extension TackyAPI {
    /// At most this many ids beside a pin's first, as libtacky kept them.
    private static let maxAlso = 4

    /// The chat's pins as stored, in pin order.
    func storedPins(_ acc: String, chat: String) async -> [TackyStoredPin] {
        await syncEnsureLoaded(acc)
        return sync.value(acc, Self.pinsPrefix + chat).map { TackyStoredPin.list($0.value) } ?? []
    }

    /// The chat's pins, each looked up in the local store by its ids (`message
    /// goto_reply`, one row): `timestamp` 0 and no `message_id` for one not
    /// stored here, as 1.2's `chats pinned_messages` answered.
    func chatPinnedMessages(_ acc: String, jid: String) async throws -> [TackyTypes.PinnedMessage] {
        var out: [TackyTypes.PinnedMessage] = []
        for pin in await storedPins(acc, chat: jid) {
            var found: (timestamp: Int64, rowID: String)?
            for id in pin.ids {
                if let row = await messageStoredRow(acc, chat: jid, id: id) {
                    found = row
                    break
                }
            }
            out.append(TackyTypes.PinnedMessage(at: pin.at, id: pin.id, messageId: found?.rowID ?? "", timestamp: found?.timestamp ?? 0))
        }
        return out
    }

    /// The stored row an id names (a stanza-id, an origin-id, our own send
    /// id): nil while the message is not stored here.
    func messageStoredRow(_ acc: String, chat: String, id: String) async -> (timestamp: Int64, rowID: String)? {
        guard let reply = try? await backend.request(TackyWire.Message.gotoReply(acc: acc, chat: chat, replyId: id, limit: 1, tag: "\(chat)/pin")) else { return nil }
        let found = GotoResult(reply)
        guard found.anchor > 0 else { return nil }
        let row = found.messages.first { $0.timestamp == found.anchor }
        return (found.anchor, row?.rowID ?? "")
    }

    /// Pin a message for this account, on every device of ours; answers
    /// the chat's pins. Nothing is told to the chat.
    @discardableResult
    func chatPinMessage(_ acc: String, jid: String, message: TackyMessage) async throws -> [TackyTypes.PinnedMessage] {
        let ids = TackyStoredPin.ids(of: message, chat: jid)
        guard let first = ids.first else { throw TackyError.badReply("message without an id to pin by") }
        guard !sync.isSecret(acc, chat: jid) else { throw TackyError.backend("A secret chat's pins are not kept") }
        var pins = await storedPins(acc, chat: jid)
        if !pins.contains(where: { !Set($0.ids).isDisjoint(with: ids) }) {
            let at = Int64(Date().timeIntervalSince1970)
            pins.append(TackyStoredPin(id: first, at: at, also: Array(ids.dropFirst().prefix(Self.maxAlso))))
            try await syncSet(acc, key: Self.pinsPrefix + jid, value: TackyStoredPin.value(pins))
        }
        return try await chatPinnedMessages(acc, jid: jid)
    }

    /// Unpin the pin a message, or a pin's own id, names; answers the pins left.
    @discardableResult
    func chatUnpinMessage(_ acc: String, jid: String, ids: [String]) async throws -> [TackyTypes.PinnedMessage] {
        let names = Set(ids.filter { !$0.isEmpty })
        let pins = await storedPins(acc, chat: jid)
        let kept = pins.filter { Set($0.ids).isDisjoint(with: names) }
        if kept.count != pins.count {
            if kept.isEmpty {
                try await syncDelete(acc, key: Self.pinsPrefix + jid)
            } else {
                try await syncSet(acc, key: Self.pinsPrefix + jid, value: TackyStoredPin.value(kept))
            }
        }
        return try await chatPinnedMessages(acc, jid: jid)
    }

    @discardableResult
    func chatUnpinMessage(_ acc: String, jid: String, message: TackyMessage) async throws -> [TackyTypes.PinnedMessage] {
        try await chatUnpinMessage(acc, jid: jid, ids: TackyStoredPin.ids(of: message, chat: jid))
    }

    @discardableResult
    func chatUnpinMessage(_ acc: String, jid: String, pin: TackyTypes.PinnedMessage) async throws -> [TackyTypes.PinnedMessage] {
        try await chatUnpinMessage(acc, jid: jid, ids: [pin.id])
    }
}

// MARK: - Workspaces (1.2's tags)

extension TackyAPI {
    /// The device's own choice of folder, never synced (sync-0.md §7.1): an
    /// installation setting in the backend's store, where libtacky 1.2 kept
    /// the active tag, so it goes with the store (a reset, a backup).
    static let activeFolderSetting = "anotherim_active_folder"
    static let builtinTags: [TackyTypes.Tag] = [
        TackyTypes.Tag(builtin: true, filter: TackyTypes.TagFilter(fromWire: .object([:])), id: "all", name: "All"),
        TackyTypes.Tag(builtin: true, filter: TackyTypes.TagFilter(fromWire: .object(["unread": .bool(true)])), id: "unread", name: "Unread"),
        TackyTypes.Tag(builtin: true, filter: TackyTypes.TagFilter(fromWire: .object(["kind": .string("muc")])), id: "groupchats", name: "Groups")
    ]

    /// The built-in three, then the user's own (`workspaces`, the same value in every account's store that syncs them) in this
    /// device's order.
    func tagsList() async throws -> [TackyTypes.Tag] {
        try? await readFolders()
        return Self.builtinTags + Self.workspaceTags(sync.folders)
    }

    static func workspaceTags(_ list: TackyWorkspaces) -> [TackyTypes.Tag] {
        list.records
            .filter { record in !record.isPlainDefault && !builtinTags.contains { $0.id == record.id } }
            .map { TackyTypes.Tag(builtin: false, filter: TackyTypes.TagFilter(fromWire: $0.filter), id: $0.id, name: $0.name) }
    }

    /// This device's active folder (`all` until one is chosen).
    func tagsActive() async throws -> String {
        if let active = sync.activeFolder { return active }
        let stored = (try? await settingGet(Self.activeFolderSetting)) ?? ""
        let active = stored.isEmpty ? "all" : stored
        if sync.activeFolder == nil { sync.activeFolder = active }
        return sync.activeFolder ?? active
    }

    /// Put a folder in front on this device.
    func tagsSelect(_ id: String) async throws {
        sync.activeFolder = id
        await settingSet(Self.activeFolderSetting, value: id == "all" ? "" : id)
    }

    /// What 1.2's `tags <Changed>` said: the whole list and the active one.
    func tagsState() async -> TackyTypes.TagsChangedEvent {
        TackyTypes.TagsChangedEvent(active: (try? await tagsActive()) ?? "all", tags: (try? await tagsList()) ?? Self.builtinTags)
    }
}

// MARK: - 1.2's shapes, which the screens read

extension TackyTypes {
    /// One pinned message of a chat, as libtacky 1.2's `chats
    /// pinned_messages` answered it; since 1.3 made here from the sync
    /// store's `pins/<chat>` (`chatPinnedMessages`).
    struct PinnedMessage: Equatable, Sendable {
        /// When it was pinned (seconds).
        var at: Int64
        /// The message's id as pinned: its server stanza-id, else its origin-id, else our send id.
        var id: String
        /// The stored message's own id (Message.id) on this device, '' while the message is not stored here.
        var messageId: String?
        /// The stored message's timestamp on this device, 0 while the message is not stored here.
        var timestamp: Int64
        /// A pin for both or for everyone (`chats shared_pins`, ChatPins.swift): who pinned it (a bare
        /// JID in a 1:1 chat, a nick in a room), and whether we did; empty for the account's own pins.
        var by = ""
        var own = false
    }

    /// A chat's own pins changed, here or on another device: `pins` nil
    /// asks the reader to read the list again (`chatPinnedMessages`).
    struct ChatsPinnedMessagesEvent: Equatable, Sendable {
        var acc: String
        var jid: String?
        var pins: [TackyTypes.PinnedMessage]?
    }

    /// One folder of the chat list, as libtacky 1.2's `tags list` answered it.
    struct Tag: Equatable, Sendable {
        var builtin: Bool
        var filter: TackyTypes.TagFilter
        var id: String
        var name: String
    }

    /// The folders or the active one changed: the whole list and the active id.
    struct TagsChangedEvent: Equatable, Sendable {
        var active: String
        var tags: [TackyTypes.Tag]
    }
}
