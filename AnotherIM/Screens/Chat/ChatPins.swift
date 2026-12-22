import Foundation

/// A pin as the bar and its list take it: the account's own (the sync store's `pins/<chat>`, read by
/// TackyAPI.chatPinnedMessages) or one for both or for everyone (`chats shared_pins`).
typealias ChatPin = TackyTypes.PinnedMessage

/// The open chat's pinned messages, the account's own (anotherim-js
/// state/pins.ts): libtacky keeps them by the id every device of the account
/// finds the message by and syncs the list over a private PEP node, as it
/// does the mute list (`chats pin_message`, `unpin_message`,
/// `pinned_messages`); nothing is told to the chat. The list is read when
/// the chat opens and kept current by `chats <PinnedMessages>`, from this
/// device or another.
///
/// That event tells a change of the pinned ids only. The stamp each pin
/// carries is libtacky's lookup of its id at the time of the answer (0 for a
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
    private var eventsTask: Task<Void, Never>?
    /// Counts the stops: a start that a stop overtook while it subscribed
    /// lets its subscription go.
    private var stops = 0
    /// A read of the list is out; `true` once another is wanted after it.
    private var refreshing: Bool?
    /// `refresh` is still to ask for the shared list
    private var asksShared = false
    /// the shared list alone read again once the pages stop landing (`historyLanded`)
    private var sharedRead: Task<Void, Never>?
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
    func start(api: TackyAPI, runtime: XMPPRuntime?) async {
        self.api = api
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
        stops += 1
        eventsTask?.cancel()
        eventsTask = nil
        sharedRead?.cancel()
        sharedRead = nil
    }

    // MARK: - What the bar and the rows read

    /// The pins the bar offers, newest first: one made on another device for
    /// a message this one has not fetched is neither shown nor counted.
    var shown: [ChatPin] {
        Self.shown(pins, shared: shared)
    }

    /// The pin the bar shows now; `nil` with none to show.
    var current: TackyTypes.PinnedMessage? {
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
    func row(for pin: TackyTypes.PinnedMessage, window: [TackyMessageKey: TackyMessage]) -> Row {
        guard let key = TackyMessageKey(pin) else { return .missing }
        if let loaded = window[key] {
            return .stored(loaded)
        }
        return storedRows[key] ?? .loading
    }

    /// Whether the bar has to read a pin's row: neither the window nor this
    /// model holds it, nor is a read out.
    func needsRow(_ pin: TackyTypes.PinnedMessage, window: [TackyMessageKey: TackyMessage]) -> Bool {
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

    func rowRead(_ pin: TackyTypes.PinnedMessage, window: [TackyMessageKey: TackyMessage]) -> RowRead {
        let key = TackyMessageKey(pin)
        return RowRead(key: key, inWindow: key.map { window[$0] != nil } ?? false, drops: key.flatMap { drops[$0] } ?? 0)
    }

    /// Read a pin's row from the store when nothing holds it yet.
    func loadRow(_ pin: TackyTypes.PinnedMessage) async {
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

    func pin(_ message: TackyMessage) {
        guard Self.canPin(message) else { return }
        change(pin: true) { api, acc, jid in try await api.chatPinMessage(acc, jid: jid, message: message) }
    }

    func unpin(_ message: TackyMessage) {
        guard TackyMessageKey(message) != nil else { return }
        // The pin is found by the message's ids, or by its row on this device.
        let pinned = pins.first { TackyMessageKey($0) == TackyMessageKey(message) }
        change(pin: false) { api, acc, jid in
            if let pinned { return try await api.chatUnpinMessage(acc, jid: jid, pin: pinned) }
            return try await api.chatUnpinMessage(acc, jid: jid, message: message)
        }
    }

    /// The bar's cross: the pin it shows is unpinned.
    func unpin(_ pin: TackyTypes.PinnedMessage) {
        change(pin: false) { api, acc, jid in try await api.chatUnpinMessage(acc, jid: jid, pin: pin) }
    }

    private func change(
        pin: Bool,
        _ write: @escaping @Sendable (TackyAPI, String, String) async throws -> [TackyTypes.PinnedMessage]
    ) {
        guard let api else { return }
        let acc = owner.rawValue
        let jid = chatJID
        Task { [weak self] in
            do {
                let list = try await write(api, acc, jid)
                self?.set(list)
            } catch {
                self?.onError(pin
                    ? String(localized: "Chat.pins.pinFailed", defaultValue: "The message could not be pinned")
                    : String(localized: "Chat.pins.unpinFailed", defaultValue: "The message could not be unpinned"))
            }
        }
    }

    // MARK: - The list

    /// Read the chat's list again, keeping the one held until the answer;
    /// one read at a time, and one more after it when asked meanwhile.
    func refresh() {
        guard let api else { return }
        if refreshing != nil {
            refreshing = true
            return
        }
        refreshing = false
        asksShared = true
        let acc = owner.rawValue
        let jid = chatJID
        Task { [weak self] in
            let list = try? await api.chatPinnedMessages(acc, jid: jid)
            guard let self else { return }
            if let list { set(list) }
            // the shared ones after the own are in: their read never holds the own list back
            asksShared = false
            if let shared = await readShared() { setShared(shared) }
            let again = refreshing == true
            refreshing = nil
            if again { refresh() }
        }
    }

    /// A page of the chat's history landed. A pin set or taken away in the clear counts only until its message is
    /// known to have come under OMEMO 2 (libtacky docs/protocol/pin-0.md), which a page may tell, and no event says
    /// so: the shared list is read again after it. One read serves every page landed within `pagesGather`, and none is
    /// added to a `refresh` that has not asked for the list yet.
    func historyLanded() {
        guard api != nil, !asksShared, sharedRead == nil else { return }
        sharedRead = Task { [weak self] in
            try? await Task.sleep(for: Self.pagesGather)
            guard let self, !Task.isCancelled else { return }
            sharedRead = nil
            if let list = await readShared() { setShared(list) }
        }
    }

    private static let pagesGather: Duration = .milliseconds(300)

    /// A list from an answer or an event. The rows read for pins no longer
    /// there are dropped, and those read at a stamp their pin no longer
    /// carries (read again at the new one); the bar shows a pin just made,
    /// and starts again from the newest pin when the one it showed went.
    func set(_ list: [TackyTypes.PinnedMessage]) {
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
    private nonisolated static func stamps(_ pins: [TackyTypes.PinnedMessage]) -> [TackyMessageKey: Int64] {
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

        case .pinnedMessages(let changed):
            return ours(changed.jid ?? "")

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
        case .pinnedMessages(let changed):
            // libtacky 1.3: the sync store tells the ids alone; the list is read again.
            if let pins = changed.pins { set(pins) } else { refresh() }

        case .connectionState(.ready):
            refresh()

        case .messageCleared:
            // The pins stay, naming rows that are gone.
            forget { _ in true }
            if !(pins + shared).isEmpty { refresh() }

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
            if Self.isStale(pins + shared, after: kind) {
                // Only the rows the event names are read again (pins.ts `#forget`).
                let named = Self.named(pins + shared, by: kind)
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
    nonisolated static func named(_ pins: [TackyTypes.PinnedMessage], by kind: XMPPEventKind) -> Set<TackyMessageKey> {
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
    nonisolated static func isStale(_ pins: [TackyTypes.PinnedMessage], after kind: XMPPEventKind) -> Bool {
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

// MARK: - The shared pins

extension ChatPinsModel {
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
        guard !shared.isEmpty else { return [] }
        let from = messages.first?.timestamp ?? 0
        var byID: [String: Int] = [:]
        var byStamp: [Int64: Int] = [:]
        for (index, row) in messages.enumerated() {
            if byID[row.rowID] == nil { byID[row.rowID] = index }
            if byStamp[row.timestamp] == nil { byStamp[row.timestamp] = index }
        }
        return shared.compactMap { pin in
            let stamp = pin.at * 1_000_000
            guard stamp > 0, stamp >= from else { return nil }
            let found = [
                pin.messageId.flatMap { $0.isEmpty ? nil : byID[$0] },
                pin.timestamp > 0 ? byStamp[pin.timestamp] : nil
            ].compactMap(\.self).min()
            let pinned = found.map { messages[$0] }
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
