import Foundation

/// "Hide messages from …" in a room (anotherim-js state/hidden-senders.ts, views/hide-sender.ts): a local ignore,
/// nothing sent to the room. A hidden person's messages, the old and the new, are drawn folded ("Hidden message"),
/// whose menu has Show (that one message, while the chat is open) and Stop hiding; a message shown has Hide, which
/// folds it again.
///
/// Kept in the account's sync store (TackySync.swift), so every device of the account hides the same people, one
/// key per person and room: `hide/<room>/occ:<occupant id>` by the id the room vouches for, which a nick change does
/// not move; else `…/jid:<bare JID>` by the real JID the room shows; else `…/nick:<nick>`. The value is
/// `{"nick", "at"}`: their nick when hidden, and when (ms).
@MainActor
final class ChatHiddenSenders: ObservableObject {
    /// Who wrote a room message, as far as it is known.
    struct Sender: Equatable {
        var occupantID = ""
        var jid = ""
        var nick = ""
    }

    /// The room's keys as this device holds them.
    @Published private(set) var keys: Set<String> = []
    /// Messages shown by Show, until the chat is left.
    @Published private(set) var shown: Set<TackyMessageKey> = []

    let owner: BareJID
    /// the room's bare JID
    let room: String
    var onError: (String) -> Void = { _ in }

    private var api: TackyAPI?
    private var eventsTask: Task<Void, Never>?

    init(owner: BareJID, room: String) {
        self.owner = owner
        self.room = room.lowercased()
    }

    deinit {
        eventsTask?.cancel()
    }

    func start(api: TackyAPI, runtime: XMPPRuntime?) async {
        self.api = api
        if eventsTask == nil, let runtime {
            let owner = owner
            let room = room
            let events = await runtime.events { event in
                guard event.account == owner else { return false }
                switch event.kind {
                case .hiddenSenders(let changed): return changed.lowercased() == room
                case .connectionState(.ready): return true
                default: return false
                }
            }
            eventsTask = Task { [weak self] in
                for await _ in events {
                    guard !Task.isCancelled else { return }
                    self?.read()
                }
            }
        }
        await api.syncEnsureLoaded(owner.rawValue)
        read()
    }

    func stop() {
        eventsTask?.cancel()
        eventsTask = nil
    }

    private func read() {
        guard let api else { return }
        let now = Set(api.sync.entries(owner.rawValue, prefix: Self.prefix(room)).map(\.key))
        if now != keys { keys = now }
    }

    /// someone is hidden by the real JID, which only the room's occupants tell of a message
    var namesByJID: Bool {
        let named = Self.prefix(room) + "jid:"
        return keys.contains { $0.hasPrefix(named) }
    }

    // MARK: - What the rows read

    /// Whether a message's sender is hidden here.
    func hides(_ sender: Sender?) -> Bool {
        Self.hidden(keys, room: room, sender: sender)
    }

    /// Whether a row is drawn folded: its sender hidden, and Show not pressed on it.
    func veils(_ message: TackyMessage, sender: Sender?) -> Bool {
        guard !keys.isEmpty, !message.isOutgoing, !message.retracted else { return false }
        return hides(sender) && !isShown(message)
    }

    func isShown(_ message: TackyMessage) -> Bool {
        TackyMessageKey(message).map(shown.contains) ?? false
    }

    // MARK: - Acts

    /// Show one hidden message; the sender stays hidden.
    func show(_ message: TackyMessage) {
        guard let key = TackyMessageKey(message) else { return }
        shown.insert(key)
    }

    /// Fold a message Show unfolded again.
    func fold(_ message: TackyMessage) {
        guard let key = TackyMessageKey(message) else { return }
        shown.remove(key)
    }

    /// Hide `sender`'s messages here: by the occupant id, else the real JID, else the nick.
    func hide(_ sender: Sender) {
        guard let api, let key = Self.keys(room: room, sender: sender).first, !key.hasSuffix("nick:") else { return }
        let acc = owner.rawValue
        guard api.sync.value(acc, key) == nil else { return }
        let text = Self.value(nick: sender.nick)
        write { try await api.syncSet(acc, key: key, value: text) }
    }

    /// Stop hiding `sender` here: every key that names them goes.
    func unhide(_ sender: Sender) {
        guard let api else { return }
        let acc = owner.rawValue
        let named = Self.keys(room: room, sender: sender).filter { api.sync.value(acc, $0) != nil }
        write {
            for key in named { try await api.syncDelete(acc, key: key) }
        }
    }

    private func write(_ change: @escaping @Sendable () async throws -> Void) {
        Task { [weak self] in
            do {
                try await change()
            } catch {
                self?.onError(error.localizedDescription)
            }
            self?.read()
        }
    }

    // MARK: - Keys

    /// Where a room's keys start: `hide/<room's bare JID, lowercase>/`.
    nonisolated static func prefix(_ room: String) -> String {
        TackyAPI.hidePrefix + room.lowercased() + "/"
    }

    /// A key's value: `nick` and when (ms), now unless given.
    nonisolated static func value(nick: String, at: Int64 = Int64(Date().timeIntervalSince1970 * 1000)) -> String {
        let value: [String: Any] = ["nick": nick, "at": at]
        return (try? JSONSerialization.data(withJSONObject: value)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }

    /// A key's value with another nick, its time kept.
    nonisolated static func value(_ value: String, nick: String) -> String {
        let at = (try? JSONValue.parse(value))?["at"].int64Value ?? 0
        return Self.value(nick: nick, at: at > 0 ? at : Int64(Date().timeIntervalSince1970 * 1000))
    }

    /// The nick a key's value keeps; "" for none.
    nonisolated static func nick(ofValue value: String) -> String {
        (try? JSONValue.parse(value))?["nick"].stringValue ?? ""
    }

    /// The keys that could name `sender` in `room`, the occupant id's first.
    nonisolated static func keys(room: String, sender: Sender) -> [String] {
        let base = prefix(room)
        var out: [String] = []
        if !sender.occupantID.isEmpty { out.append(base + "occ:" + sender.occupantID) }
        if !sender.jid.isEmpty { out.append(base + "jid:" + sender.jid.lowercased()) }
        if !sender.nick.isEmpty { out.append(base + "nick:" + sender.nick) }
        return out
    }

    /// Whether `sender` is on the room's list: by the occupant id, by the real JID, or by the nick, the nick only
    /// for a message with no occupant id, so whoever takes a hidden nick later in a room that vouches for ids is
    /// not hidden by it.
    nonisolated static func hidden(_ keys: Set<String>, room: String, sender: Sender?) -> Bool {
        guard let sender, !keys.isEmpty else { return false }
        let base = prefix(room)
        if !sender.occupantID.isEmpty, keys.contains(base + "occ:" + sender.occupantID) { return true }
        if !sender.jid.isEmpty, keys.contains(base + "jid:" + sender.jid.lowercased()) { return true }
        return sender.occupantID.isEmpty && !sender.nick.isEmpty && keys.contains(base + "nick:" + sender.nick)
    }

    /// Whether a message `nick` sent into `room` is from someone hidden there (anotherim-js `fromHidden`): by the
    /// occupant id it came with, else whoever holds the nick now, and by the real JID the room shows of them
    nonisolated static func hidesSender(api: TackyAPI, acc: String, room: String, nick: String, occupantID: String) async -> Bool {
        let keys = Set(api.sync.entries(acc, prefix: prefix(room)).map(\.key))
        guard !keys.isEmpty, !nick.isEmpty else { return false }
        let occupant = try? await api.mucOccupants(acc, jid: RoomAddress.room(room))
            .first { occupantID.isEmpty ? $0.nick == nick : $0.occupantId == occupantID }
        let jid = occupant?.jid.map { RoomAddress.room($0) } ?? ""
        return hidden(keys, room: room, sender: Sender(occupantID: occupant?.occupantId ?? occupantID, jid: jid, nick: nick))
    }

    /// The sender of another's room message: its occupant id and nick, and their real JID where the room shows it;
    /// none for ours, a notice, a withdrawn or unreadable row.
    nonisolated static func sender(of message: TackyMessage, jids: RoomRealJIDs) -> Sender? {
        guard !message.isOutgoing, !message.retracted, message.unreadable.isEmpty, message.call == nil else { return nil }
        let nick = message.nick
        guard !nick.isEmpty || !message.occupantID.isEmpty else { return nil }
        return Sender(occupantID: message.occupantID, jid: jids.author(occupantID: message.occupantID, nick: nick), nick: nick)
    }
}

/// What a room message's menu offers of hiding its sender (anotherim-js hide-sender.ts)
enum ChatHideMenu: Equatable {
    case none
    /// "Hide messages from ‹nick›"
    case offer(nick: String)
    /// the sender is hidden and this message folded: Show, Stop hiding
    case folded
    /// the sender is hidden and this message shown by Show: Hide, Stop hiding
    case shown
}

enum ChatHideAct {
    case hide, stop, show, fold
}

/// The rows a room folds (`ChatRowMarks`): its hidden people's keys, the rows shown by Show, and the real JIDs the
/// room showed when marked
struct ChatHidingMark: Equatable {
    let room: String
    let keys: Set<String>
    let shown: Set<TackyMessageKey>
    let realJIDs: RoomRealJIDs

    func veils(_ message: TackyMessage) -> Bool {
        guard !keys.isEmpty, let sender = ChatHiddenSenders.sender(of: message, jids: realJIDs) else { return false }
        return ChatHiddenSenders.hidden(keys, room: room, sender: sender) && !(TackyMessageKey(message).map(shown.contains) ?? false)
    }

    /// Whether a mention is from someone hidden; Show on its row changes nothing.
    func hides(_ row: ChatMentions.Row) -> Bool {
        let jid = realJIDs.author(occupantID: row.occupantID, nick: row.nick)
        return ChatHiddenSenders.hidden(keys, room: room, sender: .init(occupantID: row.occupantID, jid: jid, nick: row.nick))
    }
}
