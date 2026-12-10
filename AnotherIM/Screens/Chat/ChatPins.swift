import Foundation

/// The open chat's pinned messages, the account's own (anotherim-js
/// state/pins.ts): kept in the account's sync store (`ChatPinStore`) by the
/// ids every device of the account finds the message by, and so on every
/// device of the account; nothing is told to the chat. The list is read when
/// the chat opens and kept current by the store's changes, from this device
/// or another; each pin is looked up in the local store by its ids
/// (`message goto_reply`).
///
/// The store tells a change of the pinned ids only. The stamp each pin
/// carries is that lookup's at the time (0 for a
/// message not stored here), so a list kept here goes stale whenever what an
/// id names moves without the ids changing: the history cleared, a send of
/// ours confirmed under the server's stamp, a row removed or deleted here,
/// or the pinned message arriving after the pin. Those events, and a
/// reconnect, read the list again; the old one stays meanwhile.
///
/// The words the bar shows come from the row the chat's window holds, else
/// from the store (`message goto -source local -limit 1`), kept here until
/// the pin goes, so a pin older than the window still has its words. An
/// edit or a retraction is written into a kept row; one an event moves or
/// takes away is dropped alone, and the bar reads it again.
@MainActor
final class ChatPinsModel: ObservableObject {
    /// What the bar knows of a pinned row: being read, read, or not in the store.
    enum Row: Equatable {
        case loading
        case stored(TackyMessage)
        case missing
    }

    /// The chat's pins in pinning order, each looked up here.
    @Published private(set) var pins: [ChatPin] = []
    /// The chat's pins for both or for everyone (`chats shared_pins`), oldest first: told to the chat, set by
    /// whoever may, kept by `chats SharedPins` (anotherim-js state/shared-pins.ts)
    @Published private(set) var shared: [ChatPin] = []
    /// Which pin the bar shows: 0 the newest, 1 the one pinned before it, ...
    @Published private(set) var cursor = 0
    /// The pinned rows read from the store, by the key of the pin naming them.
    @Published private(set) var storedRows: [TackyMessageKey: Row] = [:]

    let owner: BareJID
    /// The `jid` of every `chats` frame: the chat list's own key for the
    /// chat, `room@service?join` for a room, as the drafts are keyed.
    let chatJID: String
    /// Said in the chat's toast: "The message could not be pinned.", ...
    var onError: (String) -> Void = { _ in }

    /// Whether the chat is a secret one, whose pins stay on this device.
    var isSecret: () -> Bool = { false }
    /// Whether we may pin for both or for everyone here now (`ChatViewModel.canPinShared`).
    var canShare: () -> Bool = { false }

    private var api: TackyAPI?
    private var sync: SyncStore?
    private var listener: UUID?
    private var eventsTask: Task<Void, Never>?
    /// Counts the stops: a start that a stop overtook while it subscribed
    /// lets its subscription go.
    private var stops = 0
    /// A read of the list is out; `true` once another is wanted after it.
    private var refreshing: Bool?
    /// The row reads out, by key, each with its own number: an answer to a
    /// read since dropped (the row moved, the history cleared) is not kept.
    private var rowReads: [TackyMessageKey: Int] = [:]
    private var rowReadCount = 0
    /// How often each kept row was dropped, for the bar's read to run again.
    private var drops: [TackyMessageKey: Int] = [:]

    init(owner: BareJID, chatJID: String) {
        self.owner = owner
        self.chatJID = chatJID
    }

    deinit {
        eventsTask?.cancel()
    }

    // MARK: - Lifecycle

    /// The chat is on screen: its pins are read, and kept current from the
    /// runtime's events until `stop`. Opening it again reads them again, as
    /// web does whenever the chat is opened.
    func start(api: TackyAPI, sync: SyncStore, runtime: XMPPRuntime?) async {
        self.api = api
        self.sync = sync
        if listener == nil {
            let owner = owner
            let key = ChatPinStore.key(chatJID)
            listener = sync.listen(prefix: key) { [weak self] change in
                guard change.account == owner, change.key == key else { return }
                self?.heardStored(change.value)
            }
        }
        if eventsTask == nil, let runtime {
            let owner = owner
            let chatJID = chatJID
            let stopped = stops
            let events = await runtime.events { ChatPinsModel.wants($0, owner: owner, chatJID: chatJID) }
            let task = Task { [weak self] in
                for await event in events {
                    guard !Task.isCancelled else { return }
                    self?.handle(event.kind)
                }
            }
            // Stopped, or started again, while subscribing: this one ends
            // at once rather than run beside the other for good.
            if stopped != stops || eventsTask != nil {
                task.cancel()
            } else {
                eventsTask = task
            }
        }
        refresh()
    }

    func stop() {
        if let listener {
            sync?.forget(listener)
            self.listener = nil
        }
        stops += 1
        eventsTask?.cancel()
        eventsTask = nil
    }

    // MARK: - What the bar and the rows read

    /// The pins the bar offers, newest first: one made on another device for
    /// a message this one has not fetched is neither shown nor counted.
    var shown: [ChatPin] {
        Self.shown(pins, shared: shared)
    }

    /// The pin the bar shows now; `nil` with none to show.
    var current: ChatPin? {
        let list = shown
        guard !list.isEmpty else { return nil }
        return list[cursor % list.count]
    }

    /// The keys of every pinned row stored here, for the rows' pin glyph and
    /// the menu's Pin / Unpin.
    var pinnedKeys: Set<TackyMessageKey> {
        Set(pins.compactMap(TackyMessageKey.init)).union(sharedKeys)
    }

    func isPinned(_ message: TackyMessage) -> Bool {
        guard let key = TackyMessageKey(message) else { return false }
        return pinnedKeys.contains(key)
    }

    /// A message can be pinned when it has a key, is not a tombstone and is
    /// not a logged call: there is nothing in either to come back to.
    nonisolated static func canPin(_ message: TackyMessage) -> Bool {
        !message.retracted && message.call == nil && TackyMessageKey(message) != nil
    }

    /// The pins worth showing, newest pinned first, a shared one before an own one pinned at the same moment, a
    /// message pinned both ways once, as shared (anotherim-js pin-entries.ts `pinEntries`).
    nonisolated static func shown(_ pins: [ChatPin], shared: [ChatPin] = []) -> [ChatPin] {
        struct Entry {
            let pin: ChatPin
            let shared: Bool
            let order: Int
        }
        var seen = Set<TackyMessageKey>()
        var entries: [Entry] = []
        for (isShared, list) in [(true, shared), (false, pins)] {
            for (order, pin) in list.enumerated() {
                guard let key = TackyMessageKey(pin), seen.insert(key).inserted else { continue }
                entries.append(Entry(pin: pin, shared: isShared, order: order))
            }
        }
        return entries.sorted { lhs, rhs in
            if lhs.pin.at != rhs.pin.at { return lhs.pin.at > rhs.pin.at }
            if lhs.shared != rhs.shared { return lhs.shared }
            return lhs.order > rhs.order
        }.map(\.pin)
    }

    /// The row of a pin: the one the window holds (its pinned rows by key,
    /// `ChatRowMarks.pinnedRows`), else the one read from the store, else
    /// `.loading` until `loadRow` has read it.
    func row(for pin: ChatPin, window: [TackyMessageKey: TackyMessage]) -> Row {
        guard let key = TackyMessageKey(pin) else { return .missing }
        if let loaded = window[key] {
            return .stored(loaded)
        }
        return storedRows[key] ?? .loading
    }

    /// Whether the bar has to read a pin's row: neither the window nor this
    /// model holds it, nor is a read out.
    func needsRow(_ pin: ChatPin, window: [TackyMessageKey: TackyMessage]) -> Bool {
        guard let key = TackyMessageKey(pin) else { return false }
        return window[key] == nil && storedRows[key] == nil
    }

    /// What the bar's read of a pin's row is keyed by: the row, whether the
    /// window holds it, and how often its kept row was dropped -- so the
    /// read runs again for the same pin when the window lets the row go or
    /// an event drops it, and not when the read itself starts.
    struct RowRead: Hashable {
        let key: TackyMessageKey?
        let inWindow: Bool
        let drops: Int
    }

    func rowRead(_ pin: ChatPin, window: [TackyMessageKey: TackyMessage]) -> RowRead {
        let key = TackyMessageKey(pin)
        return RowRead(key: key, inWindow: key.map { window[$0] != nil } ?? false, drops: key.flatMap { drops[$0] } ?? 0)
    }

    /// Read a pin's row from the store when nothing holds it yet.
    func loadRow(_ pin: ChatPin) async {
        guard let key = TackyMessageKey(pin), storedRows[key] == nil, let api else { return }
        guard pin.timestamp > 0 else {
            storedRows[key] = .missing
            return
        }
        storedRows[key] = .loading
        rowReadCount += 1
        let read = rowReadCount
        rowReads[key] = read
        let found: Row
        do {
            let rows = try await api.messageStoredRow(owner.rawValue, chat: chatJID, timestamp: pin.timestamp)
            let match = rows.first { TackyMessageKey($0) == key } ?? rows.first { $0.timestamp == pin.timestamp }
            found = match.map(Row.stored) ?? .missing
        } catch {
            found = .missing
        }
        // Forgotten while out (the pin gone, the history cleared, the row
        // moved and read again): not kept.
        guard rowReads[key] == read, storedRows[key] == .loading else { return }
        rowReads[key] = nil
        // The bar went, or its read was superseded: nothing was learned.
        storedRows[key] = Task.isCancelled ? nil : found
    }

    /// Drop kept rows, and the reads out for them, so the bar reads them again.
    private func forget(_ drop: (TackyMessageKey) -> Bool) {
        rowReads = rowReads.filter { !drop($0.key) }
        let kept = storedRows.filter { !drop($0.key) }
        guard kept.count != storedRows.count else { return }
        for key in storedRows.keys where kept[key] == nil {
            drops[key, default: 0] += 1
        }
        storedRows = kept
    }

    /// The one line the bar shows for a row: its words, the deletion's, or
    /// "Attachment" for a file without a caption.
    nonisolated static func preview(_ row: Row) -> String {
        switch row {
        case .loading:
            return ""

        case .missing:
            return String(localized: "Chat.pins.furtherUp", defaultValue: "A message further up")

        case .stored(let message):
            if message.retracted { return message.retractedWords }
            let words = message.body.split(whereSeparator: \.isNewline).joined(separator: " ")
            return words.isEmpty ? String(localized: "Chat.pins.attachment", defaultValue: "Attachment") : words
        }
    }

    // MARK: - Actions

    /// The bar was tapped: the next tap goes to the pin before this one, round and round.
    func advance() {
        let count = shown.count
        cursor = count > 0 ? (cursor + 1) % count : 0
    }

    /// Pinned at the foot of the chat's pins.
    func pin(_ message: TackyMessage) {
        guard Self.canPin(message) else { return }
        let jid = chatJID
        change(failure: String(localized: "Chat.pins.pinFailed", defaultValue: "The message could not be pinned")) { list in
            ChatPinStore.pinning(message, in: jid, to: list, at: Date())
        }
    }

    func unpin(_ message: TackyMessage) {
        guard let key = TackyMessageKey(message) else { return }
        unpin(key, message: message)
    }

    /// The bar's cross: the pin it shows is unpinned.
    func unpin(_ pin: ChatPin) {
        guard let key = TackyMessageKey(pin) else { return }
        unpin(key, message: nil)
    }

    // MARK: - The list

    /// Read the chat's list again, keeping the one held until the answer;
    /// one read at a time, and one more after it when asked meanwhile, whose
    /// answer alone is kept: the one before may predate the change that asked.
    func refresh() {
        guard api != nil else { return }
        if refreshing != nil {
            refreshing = true
            return
        }
        refreshing = false
        Task { [weak self] in
            let list = await self?.resolved()
            let shared = await self?.readShared()
            guard let self else { return }
            let again = refreshing == true
            refreshing = nil
            if again {
                refresh()
                return
            }
            if let list { set(list) }
            if let shared { setShared(shared) }
        }
    }

    /// A list from an answer or an event. The rows read for pins no longer
    /// there are dropped, and those read at a stamp their pin no longer
    /// carries (read again at the new one); the bar shows a pin just made,
    /// and starts again from the newest pin when the one it showed went.
    func set(_ list: [ChatPin]) {
        guard list != pins else { return }
        showing { pins = list }
    }

    /// The shared pins from an answer or `chats SharedPins`, as `set` takes the own.
    func setShared(_ list: [ChatPin]) {
        guard list != shared else { return }
        showing { shared = list }
    }

    /// a list changed: the bar shows a pin just made, keeps the one it showed, else starts from the newest
    private func showing(_ apply: () -> Void) {
        let before = current
        let readAt = Self.stamps(pins + shared)
        apply()
        let stamps = Self.stamps(pins + shared)
        forget { stamps[$0] == nil || stamps[$0] != readAt[$0] }
        if let added = shown.firstIndex(where: { TackyMessageKey($0).map { readAt[$0] == nil } ?? false }) {
            cursor = added
        } else if let before, let at = shown.firstIndex(where: { TackyMessageKey($0) == TackyMessageKey(before) }) {
            cursor = at
        } else {
            cursor = 0
        }
    }

    /// The stamp each pin carries, by the key of the row it names.
    private nonisolated static func stamps(_ pins: [ChatPin]) -> [TackyMessageKey: Int64] {
        var stamps: [TackyMessageKey: Int64] = [:]
        for pin in pins {
            if let key = TackyMessageKey(pin) { stamps[key] = pin.timestamp }
        }
        return stamps
    }
}

// MARK: - Events

extension ChatPinsModel {
    nonisolated static func wants(_ event: XMPPEvent, owner: BareJID, chatJID: String) -> Bool {
        guard event.account == owner else { return false }
        let ours = { (jid: String) in RoomAddress.sameChat(jid, chatJID) }
        switch event.kind {
        case .connectionState(.ready):
            return true

        case .messageCleared(let jid):
            return jid.isEmpty || ours(jid)

        case .messageNew(let jid, _), .messageRemoved(let jid, _), .messageDeleted(let jid, _), .messageConfirmed(let jid, _, _, _):
            return ours(jid)

        case .messageEdited(let jid, _), .messageRetracted(let jid, _, _, _):
            return ours(jid)

        case .chatSharedPins(let event):
            return ours(event.jid ?? "")

        default:
            return false
        }
    }

    /// One event for this chat (`wants` picked it).
    func handle(_ kind: XMPPEventKind) {
        switch kind {
        case .connectionState(.ready):
            refresh()

        case .messageCleared:
            // The pins stay, naming rows that are gone.
            forget { _ in true }
            if !pins.isEmpty { refresh() }

        case .chatSharedPins(let event):
            if let list = event.pins { setShared(list.map(ChatPin.init(shared:))) } else { refresh() }

        case .messageEdited(_, let message):
            // An edit re-sends the row (pins.ts): written into the one kept.
            keep { $0.timestamp == message.timestamp || TackyMessageKey($0) == TackyMessageKey(message) ? message : nil }

        case .messageRetracted(_, let timestamp, _, _):
            // A retraction leaves its tombstone: the bar says "Message deleted".
            keep { row in
                guard row.timestamp == timestamp else { return nil }
                var fields = row.raw.objectValue
                fields["retracted"] = .bool(true)
                fields["content"] = nil
                return TackyMessage(.object(fields))
            }

        default:
            if Self.isStale(pins, after: kind) {
                // Only the rows the event names are read again (pins.ts `#forget`).
                let named = Self.named(pins, by: kind)
                forget { named.contains($0) }
                refresh()
            }
        }
    }

    /// A kept row's new form, where `change` gives one.
    private func keep(_ change: (TackyMessage) -> TackyMessage?) {
        var rows = storedRows
        for (key, row) in storedRows {
            guard case .stored(let message) = row, let changed = change(message), changed != message else { continue }
            rows[key] = .stored(changed)
        }
        if rows != storedRows { storedRows = rows }
    }

    /// The keys of the pins whose rows an event moves or takes away; every
    /// pin for an expiry that names no stamp (`message Expired`, its
    /// `timestamp` optional, comes as `messageRemoved` of 0).
    nonisolated static func named(_ pins: [ChatPin], by kind: XMPPEventKind) -> Set<TackyMessageKey> {
        let keyed = pins.compactMap { pin in TackyMessageKey(pin).map { (pin, $0) } }
        switch kind {
        case .messageConfirmed(_, let timestamp, _, _):
            return Set(keyed.filter { $0.0.timestamp == timestamp }.map(\.1))

        case .messageRemoved(_, let timestamp):
            return Set(keyed.filter { timestamp == 0 || $0.0.timestamp == timestamp }.map(\.1))

        case .messageDeleted(_, let ids):
            return Set(keyed.filter { ids.contains($0.0.messageId ?? "") }.map(\.1))

        default:
            return []
        }
    }

    /// Whether an event about a row leaves the list naming it wrongly: a row
    /// that moved (the pin's stamp is its old one), one gone, or the message
    /// an unresolved pin names arriving -- only that one, by its ids, or
    /// every message of the chat would read the list again.
    nonisolated static func isStale(_ pins: [ChatPin], after kind: XMPPEventKind) -> Bool {
        guard !pins.isEmpty else { return false }
        let stamps = Set(pins.map(\.timestamp).filter { $0 > 0 })
        switch kind {
        case .messageConfirmed(_, let timestamp, let moved, _):
            return moved != 0 && moved != timestamp && stamps.contains(timestamp)

        case .messageRemoved(_, let timestamp):
            // 0: an expiry naming no stamp, read again as web does for any.
            return timestamp == 0 || stamps.contains(timestamp)

        case .messageDeleted(_, let ids):
            let rows = Set(pins.compactMap(\.messageId).filter { !$0.isEmpty })
            return ids.contains { rows.contains($0) }

        case .messageNew(_, let message):
            let ids = [message.serverID, message.ownID, message.originID].filter { !$0.isEmpty }
            return pins.contains { TackyMessageKey($0) == nil && ids.contains($0.id) }

        default:
            return false
        }
    }
}

// MARK: - The store

extension ChatPinsModel {
    private func unpin(_ key: TackyMessageKey, message: TackyMessage?) {
        let here = Set(pins.filter { TackyMessageKey($0) == key }.map(\.id))
        let jid = chatJID
        change(failure: String(localized: "Chat.pins.unpinFailed", defaultValue: "The message could not be unpinned")) { list in
            ChatPinStore.unpinning(message, here: here, in: jid, from: list)
        }
    }

    /// The stored list read, changed and written back; `edit` answers nil for a change that cannot be made.
    private func change(failure: String, _ edit: @escaping ([ChatPin]) -> [ChatPin]?) {
        Task { [weak self] in
            guard let self else { return }
            do {
                let before = try await stored()
                guard let after = edit(before) else { throw TackyError.badReply("message without an id") }
                if after != before { try await write(after) }
            } catch {
                onError(failure)
                // the store put back what it held, telling nobody
                refresh()
            }
        }
    }

    private var storeKey: String {
        ChatPinStore.key(chatJID)
    }

    private var secretKey: String {
        SecretChat.key(owner.rawValue, chatJID)
    }

    /// The setting that holds the secret chats' pins; nil when the settings do not answer.
    private func secretMap() async -> [String: JSONValue]? {
        guard let api, let raw = try? await api.settingGet(ChatPinStore.secretSetting) else { return nil }
        return SecretChat.map(raw)
    }

    /// The chat's pins as kept, not looked up yet; throws when the account's store could not be read.
    private func stored() async throws -> [ChatPin] {
        if isSecret() {
            return ChatPinStore.stored(await secretMap()?[secretKey])
        }
        guard let sync else { return [] }
        if !sync.isLoaded(owner) { await sync.load(owner) }
        guard sync.isLoaded(owner) else { throw XMPPError.notRunning }
        return ChatPinStore.stored(sync.value(owner, storeKey)?.value)
    }

    /// Keep the list; an empty one deletes the key. The store tells the change, which reads the list again.
    private func write(_ list: [ChatPin]) async throws {
        guard isSecret() else {
            guard let sync else { throw XMPPError.notRunning }
            try await sync.set(owner, storeKey, list.isEmpty ? nil : ChatPinStore.value(list).serialized())
            return
        }
        guard let api, var map = await secretMap() else { throw XMPPError.notRunning }
        map[secretKey] = list.isEmpty ? nil : ChatPinStore.value(list)
        await api.settingSet(ChatPinStore.secretSetting, value: map.isEmpty ? "" : JSONValue.object(map).serialized())
        refresh()
    }

    /// The chat's key changed in the store, here or on another device.
    private func heardStored(_ value: SyncValue?) {
        if isSecret() {
            if value != nil { Task { [weak self] in await self?.adopt() } }
        } else {
            if value == nil { set([]) }
            refresh()
        }
    }

    /// A secret chat's entry in the store is no list of the store's: its pins are taken here when
    /// this device keeps none for the chat, then the entry is deleted.
    private func adopt() async {
        guard let sync, let map = await secretMap() else { return }
        let there = ChatPinStore.stored(sync.value(owner, storeKey)?.value)
        if !there.isEmpty, ChatPinStore.stored(map[secretKey]).isEmpty {
            try? await write(there)
        }
        try? await sync.set(owner, storeKey, nil)
    }

    /// The chat's shared pins; nil before the model was started or when not read. A secret chat has none.
    private func readShared() async -> [ChatPin]? {
        guard let api, !isSecret() else { return nil }
        return (try? await api.chatsSharedPins(owner.rawValue, chat: chatJID))?.map(ChatPin.init(shared:))
    }

    /// A shared pin set or taken away; the answer is the list after it, `chats SharedPins` tells it again.
    private func changeShared(failure: String, _ call: @escaping (TackyAPI, String, String) async throws -> [TackyTypes.SharedPin]) {
        guard let api else { return }
        let acc = owner.rawValue
        let chat = chatJID
        Task { [weak self] in
            do {
                let list = try await call(api, acc, chat)
                self?.setShared(list.map(ChatPin.init(shared:)))
            } catch {
                self?.onError(failure)
            }
        }
    }

    /// The chat's stored pins, each looked up here by its ids; nil before the model was started or when the store was not read.
    private func resolved() async -> [ChatPin]? {
        guard let api else { return nil }
        if isSecret(), sync?.value(owner, storeKey) != nil { await adopt() }
        guard var list = try? await stored() else { return nil }
        for index in list.indices {
            for id in ChatPinStore.ids(of: list[index], in: chatJID) {
                guard let found = await api.messageStoredRow(owner.rawValue, chat: chatJID, id: id) else { continue }
                list[index].timestamp = found.timestamp
                list[index].messageId = found.rowID
                break
            }
        }
        return list
    }
}

extension ChatPin {
    /// a shared pin as the bar and the list take a pin: when it was pinned, its id, the row it names here
    init(shared pin: TackyTypes.SharedPin) {
        self.init(at: pin.at, id: pin.id, messageId: pin.messageId, timestamp: pin.timestamp, by: pin.by, own: pin.own)
    }
}

// MARK: - Lines in the chat

extension ChatPinsModel {
    /// A line for each pin for both or for everyone set within the rows on screen or after them, where it was
    /// set: "Name pinned “words”" (anotherim-js state/pin-lines.ts). libtacky keeps no row for a pin's marker,
    /// so the lines are made from the shared pins; a pin for me draws none.
    func lines(among messages: [TackyMessage]) -> [TackyMessage] {
        Self.lines(shared, among: messages)
    }

    nonisolated static func lines(_ shared: [ChatPin], among messages: [TackyMessage]) -> [TackyMessage] {
        let from = messages.first?.timestamp ?? 0
        return shared.compactMap { pin in
            let stamp = pin.at * 1_000_000
            guard stamp > 0, stamp >= from else { return nil }
            let pinned = messages.first { row in
                if let id = pin.messageId, !id.isEmpty, row.rowID == id { return true }
                return pin.timestamp > 0 && row.timestamp == pin.timestamp
            }
            let words = pinned.map { $0.content?.type == .media ? $0.content?.caption ?? "" : $0.body } ?? ""
            return TackyMessage([
                "timestamp": .number(Double(stamp)),
                "is_outgoing": .bool(pin.own),
                "content": [
                    "type": .string(ChatPinsModel.lineType), "body": .string(words), "by": .string(pin.by),
                    "own": .bool(pin.own), "pinned_ts": .number(Double(pin.timestamp))
                ]
            ])
        }
    }

    /// The content type of a pin's line, a row of no backend.
    nonisolated static let lineType = "pin_line"

    /// The stamp of the message a pin's line names, 0 while it is not stored here.
    nonisolated static func pinnedTimestamp(of line: TackyMessage) -> Int64 {
        guard line.content?.wireType == lineType else { return 0 }
        return line.raw["content"]["pinned_ts"].int64Value
    }
}

// MARK: - Pins for both or for everyone

extension ChatPinsModel {
    /// A room's shared pin is for everyone, a 1:1 chat's for both.
    var sharedIsForEveryone: Bool {
        chatJID.hasSuffix("?join")
    }

    /// The keys of the rows pinned for both or for everyone.
    var sharedKeys: Set<TackyMessageKey> {
        Set(shared.compactMap(TackyMessageKey.init))
    }

    func isShared(_ pin: ChatPin) -> Bool {
        TackyMessageKey(pin).map(sharedKeys.contains) ?? false
    }

    func isPinnedForMe(_ message: TackyMessage) -> Bool {
        guard let key = TackyMessageKey(message) else { return false }
        return Set(pins.compactMap(TackyMessageKey.init)).contains(key)
    }

    func isPinnedShared(_ message: TackyMessage) -> Bool {
        TackyMessageKey(message).map(sharedKeys.contains) ?? false
    }

    /// Pinned for both or for everyone: told to the chat (`chats pin_shared`).
    func pinShared(_ message: TackyMessage) {
        let id = message.rowID
        guard Self.canPin(message), !id.isEmpty else { return }
        changeShared(failure: String(localized: "Chat.pins.pinFailed", defaultValue: "The message could not be pinned")) { api, acc, chat in
            try await api.chatsPinShared(acc, chat: chat, id: id)
        }
    }

    func unpinShared(_ message: TackyMessage) {
        guard let key = TackyMessageKey(message) else { return }
        unpinShared(key)
    }

    func unpinShared(_ pin: ChatPin) {
        guard let key = TackyMessageKey(pin) else { return }
        unpinShared(key)
    }

    private func unpinShared(_ key: TackyMessageKey) {
        guard let id = key.id else { return }
        changeShared(failure: String(localized: "Chat.pins.unpinFailed", defaultValue: "The message could not be unpinned")) { api, acc, chat in
            try await api.chatsUnpinShared(acc, chat: chat, id: id)
        }
    }

    /// Unpinned as it was pinned: for both or for everyone where it is shared, else for this account.
    func unpinAny(_ pin: ChatPin) {
        if isShared(pin) { unpinShared(pin) } else { unpin(pin) }
    }
}
