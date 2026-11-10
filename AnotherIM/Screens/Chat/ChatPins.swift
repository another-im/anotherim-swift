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
/// the pin goes, so a pin older than the window still has its words.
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
    /// A read of the list is out; `true` once another is wanted after it.
    private var refreshing: Bool?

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
            let events = await runtime.events { ChatPinsModel.wants($0, owner: owner, chatJID: chatJID) }
            eventsTask = Task { [weak self] in
                for await event in events {
                    guard !Task.isCancelled else { return }
                    self?.handle(event.kind)
                }
            }
        }
        refresh()
    }

    func stop() {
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

    /// The row of a pin: the one the window holds, else the one read from
    /// the store, else `.loading` until `loadRow` has read it.
    func row(for pin: TackyTypes.PinnedMessage, window: [TackyMessage]) -> Row {
        guard let key = TackyMessageKey(pin) else { return .missing }
        if let loaded = window.first(where: { TackyMessageKey($0) == key }) {
            return .stored(loaded)
        }
        return storedRows[key] ?? .loading
    }

    /// Read a pin's row from the store when nothing holds it yet.
    func loadRow(_ pin: TackyTypes.PinnedMessage) async {
        guard let key = TackyMessageKey(pin), storedRows[key] == nil, let api else { return }
        guard pin.timestamp > 0 else {
            storedRows[key] = .missing
            return
        }
        storedRows[key] = .loading
        let found: Row
        do {
            let rows = try await api.messageStoredRow(owner.rawValue, chat: chatJID, timestamp: pin.timestamp)
            let match = rows.first { TackyMessageKey($0) == key } ?? rows.first { $0.timestamp == pin.timestamp }
            found = match.map(Row.stored) ?? .missing
        } catch {
            found = .missing
        }
        // Forgotten while out (the pin gone, the history cleared): not kept.
        guard storedRows[key] == .loading else { return }
        storedRows[key] = found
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
            if message.retracted { return String(localized: .chatMessageDeleted) }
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
        guard Self.canPin(message), let key = TackyMessageKey(message) else { return }
        change(key, pin: true)
    }

    func unpin(_ message: TackyMessage) {
        guard let key = TackyMessageKey(message) else { return }
        change(key, pin: false)
    }

    /// The bar's cross: the pin it shows is unpinned.
    func unpin(_ pin: TackyTypes.PinnedMessage) {
        guard let key = TackyMessageKey(pin) else { return }
        change(key, pin: false)
    }

    private func change(_ key: TackyMessageKey, pin: Bool) {
        guard let api else { return }
        let acc = owner.rawValue
        let jid = chatJID
        Task { [weak self] in
            do {
                let list = pin
                    ? try await api.chatPinMessage(acc, jid: jid, key: key)
                    : try await api.chatUnpinMessage(acc, jid: jid, key: key)
                self?.set(list)
            } catch {
                self?.onError(pin
                    ? String(localized: "Chat.pins.pinFailed", defaultValue: "The message could not be pinned.")
                    : String(localized: "Chat.pins.unpinFailed", defaultValue: "The message could not be unpinned."))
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
    /// there are dropped, and the bar starts again from the newest pin when
    /// the one it showed went.
    func set(_ list: [TackyTypes.PinnedMessage]) {
        guard list != pins else { return }
        let before = current
        pins = list
        let kept = pinnedKeys
        storedRows = storedRows.filter { kept.contains($0.key) }
        if let before, let at = shown.firstIndex(where: { TackyMessageKey($0) == TackyMessageKey(before) }) {
            cursor = at
        } else {
            cursor = 0
        }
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

        default:
            return false
        }
    }

    /// One event for this chat (`wants` picked it).
    func handle(_ kind: XMPPEventKind) {
        switch kind {
        case .pinnedMessages(let changed):
            set(changed.pins ?? [])

        case .connectionState(.ready):
            refresh()

        case .messageCleared:
            // The pins stay, naming rows that are gone.
            storedRows = [:]
            if !pins.isEmpty { refresh() }

        default:
            if Self.isStale(pins, after: kind) {
                storedRows = storedRows.filter { $0.value == .loading }
                refresh()
            }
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
            return stamps.contains(timestamp)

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
