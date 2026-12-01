import Foundation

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

    /// The chat's pins in pinning order, as libtacky answered them.
    @Published private(set) var pins: [TackyTypes.PinnedMessage] = []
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

    private var api: TackyAPI?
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
    }

    // MARK: - What the bar and the rows read

    /// The pins the bar offers, newest first: one made on another device for
    /// a message this one has not fetched is neither shown nor counted.
    var shown: [TackyTypes.PinnedMessage] {
        Self.shown(pins)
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
        Set(pins.compactMap(TackyMessageKey.init))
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

    /// The pins worth showing, newest first (anotherim-js pinned-bar.ts).
    nonisolated static func shown(_ pins: [TackyTypes.PinnedMessage]) -> [TackyTypes.PinnedMessage] {
        pins.reversed().filter { TackyMessageKey($0) != nil }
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
        let acc = owner.rawValue
        let jid = chatJID
        Task { [weak self] in
            let list = try? await api.chatPinnedMessages(acc, jid: jid)
            guard let self else { return }
            if let list { set(list) }
            let again = refreshing == true
            refreshing = nil
            if again { refresh() }
        }
    }

    /// A list from an answer or an event. The rows read for pins no longer
    /// there are dropped, and those read at a stamp their pin no longer
    /// carries (read again at the new one); the bar shows a pin just made,
    /// and starts again from the newest pin when the one it showed went.
    func set(_ list: [TackyTypes.PinnedMessage]) {
        guard list != pins else { return }
        let before = current
        let readAt = Self.stamps(pins)
        pins = list
        let stamps = Self.stamps(list)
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

    // MARK: - Events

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
            if !pins.isEmpty { refresh() }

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
