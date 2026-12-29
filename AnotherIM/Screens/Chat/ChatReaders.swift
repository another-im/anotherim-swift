import Foundation

/// Who read one row of ours, newest read first (anotherim-js
/// views/room-views.ts `roomReadersOf`): the "Read by N" of its read pair,
/// and its menu's "N views" line with a few of their faces. In a room each
/// occupant whose read point reached it; in a 1:1 chat (libtacky 1.2.22)
/// the peer, once their marker covers it. Empty on a row of someone
/// else's, in a room's private chat, and while the readers are not read yet.
struct ChatReadBy: Equatable, Sendable {
    /// the chat's readers, newest first; this row's are the first `count`, shared by every row, not copied per row
    private let all: [ChatRoomReader]
    let count: Int

    static let none = ChatReadBy(readers: [])

    /// The faces the views line shows at most, overlapping (room-views.ts `VIEW_FACES`).
    static let faceLimit = 3

    init(readers: [ChatRoomReader]) {
        self.init(first: readers.count, of: readers)
    }

    init(first count: Int, of all: [ChatRoomReader]) {
        self.all = all
        self.count = count
    }

    var readers: [ChatRoomReader] { Array(all.prefix(count)) }
    var isEmpty: Bool { all.prefix(count).isEmpty }
    var names: [String] { all.prefix(count).map(\.name) }
    /// The few readers whose faces the views line shows.
    var faces: [ChatRoomReader] { Array(all.prefix(min(count, Self.faceLimit))) }

    static func == (lhs: ChatReadBy, rhs: ChatReadBy) -> Bool {
        guard lhs.count == rhs.count else { return false }
        let shared = lhs.all.withUnsafeBufferPointer { left in
            rhs.all.withUnsafeBufferPointer { left.baseAddress == $0.baseAddress }
        }
        return shared || lhs.all.prefix(lhs.count).elementsEqual(rhs.all.prefix(rhs.count))
    }
    /// "Read by 10 people".
    var title: String { Self.title(count: count) }

    static func title(count: Int) -> String {
        String(localized: "Chat.message.readBy", defaultValue: "Read by \(count) people")
    }

    /// "10 views", the menu's line (the user, 2026-11-18: "Let it work like Telegram").
    static func views(count: Int) -> String {
        String(localized: "Chat.message.views", defaultValue: "\(count) views")
    }
}

/// One reader as the rows show them -- an occupant, or a 1:1 chat's peer:
/// their name worked out once, when they came, so marking the rows walks
/// no room state.
struct ChatRoomReader: Equatable, Sendable {
    /// libtacky's key, stable across nick changes (`MessageReader.reader`).
    let reader: String
    let name: String
    /// The stamp of the newest message they read: every one at or before it is read.
    let timestamp: Int64
    /// The nick they marked under; `""` where libtacky knows none.
    var nick = ""
    /// Their real JID where the room shows it, a 1:1 peer's bare JID; `""` else.
    var realJid = ""
    /// When their read point last moved, in microseconds (`MessageReader.read_at`,
    /// libtacky 1.2.22); 0 when no time is known.
    var readAt: Int64 = 0

    /// When they read, `nil` with no time known (`readAt` 0).
    var readDate: Date? {
        readAt > 0 ? Date(timeIntervalSince1970: TimeInterval(readAt) / 1_000_000) : nil
    }
}

/// Who read the open chat (anotherim-js state/readers.ts): each read row
/// of ours carries the pair, and its menu says how many and who
/// (room-views.ts; the user, 2026-11-18: "Let it work like Telegram").
/// A room's readers are its occupants; a 1:1 chat's one reader is the
/// peer (libtacky 1.2.22), so both kinds read alike and neither has an eye.
/// libtacky keeps each reader's newest XEP-0333 displayed marker as their read point
/// (`message readers`) and tells each move as `message <Readers>`; a reader
/// of a later message read every one before it. The list is read once as
/// the room opens and kept current by the event: no row asks for its own.
/// A reconnect and a cleared history read it again, for what came meanwhile.
@MainActor
final class ChatReadersModel: ObservableObject {
    /// The chat's readers, newest read first; `nil` until read.
    @Published private(set) var readers: [ChatRoomReader]?

    let owner: BareJID
    /// A room's `room@service?join`, or a 1:1 chat's bare JID, as every `message` frame names it.
    let chatJID: String
    /// A reader's name: the nick they marked under, else what the room
    /// knows of their real JID, else the JID, else libtacky's key.
    var name: (TackyTypes.MessageReader) -> String = ChatReadersModel.plainName

    private var api: TackyAPI?
    private var eventsTask: Task<Void, Never>?
    /// Counts the stops: a start a stop overtook lets its subscription go.
    private var stops = 0
    /// A read of the list is out; `true` once another is wanted after it.
    private var refreshing: Bool?
    /// Moves told while the list was being read, laid over its answer.
    private var pending: [TackyTypes.MessageReader] = []
    /// The readers as the moves left them, by key, ahead of `readers`
    /// while a burst of moves gathers (`flush`); `nil` until read.
    private var latest: [String: ChatRoomReader]?
    /// A held flush, and when the last one landed.
    private var flushTask: Task<Void, Never>?
    private var lastFlush: ContinuousClock.Instant?

    init(owner: BareJID, chatJID: String) {
        self.owner = owner
        self.chatJID = chatJID
    }

    deinit {
        eventsTask?.cancel()
        flushTask?.cancel()
    }

    // MARK: - Lifecycle

    func start(api: TackyAPI, runtime: XMPPRuntime?) async {
        self.api = api
        if eventsTask == nil, let runtime {
            let owner = owner
            let chatJID = chatJID
            let stopped = stops
            let events = await runtime.events { ChatReadersModel.wants($0, owner: owner, chatJID: chatJID) }
            let task = Task { [weak self] in
                for await event in events {
                    guard !Task.isCancelled else { return }
                    self?.handle(event.kind)
                }
            }
            if stopped != stops || eventsTask != nil {
                task.cancel()
            } else {
                eventsTask = task
            }
        }
        // Read again on every open: the moves while it was closed went untold.
        refresh()
    }

    func stop() {
        stops += 1
        eventsTask?.cancel()
        eventsTask = nil
        flush()
    }

    /// Read the list again, keeping the one held until the answer; one
    /// read at a time, and one more after it when asked meanwhile.
    func refresh() {
        guard let api else { return }
        if refreshing != nil {
            refreshing = true
            return
        }
        refreshing = false
        pending = []
        let acc = owner.rawValue
        let jid = chatJID
        Task { [weak self] in
            let list = try? await api.messageReaders(acc, chat: jid)
            guard let self else { return }
            if let list { set(list) }
            let again = refreshing == true
            refreshing = nil
            if again { refresh() }
        }
    }

    /// An answer of `message readers`, with the moves told while it was out.
    func set(_ list: [TackyTypes.MessageReader]) {
        let rows = pending.reduce(list) { Self.merged($0, with: $1) }
        pending = []
        let shown = Self.sorted(rows.filter { !isOurs($0) }.map(resolve))
        latest = Dictionary(shown.map { ($0.reader, $0) }) { first, _ in first }
        flushTask?.cancel()
        flushTask = nil
        if shown != readers { readers = shown }
    }

    /// The moves held for the burst drawn now: one sort and one publish
    /// for the lot, where each marker sorted the readers, marked every
    /// row and redrew the chat.
    func flush() {
        flushTask?.cancel()
        flushTask = nil
        guard let latest else { return }
        let shown = Self.sorted(Array(latest.values))
        if shown != readers { readers = shown }
    }

    /// A move lands a frame after a quiet spell, then at most every
    /// `steadyGap` while they keep coming, as the chat list lands its rows.
    private func flushSoon() {
        guard flushTask == nil else { return }
        let wait = ChatsListViewModel.flushWait(lastFlush: lastFlush, now: .now)
        flushTask = Task { [weak self] in
            try? await Task.sleep(for: wait)
            guard let self, !Task.isCancelled else { return }
            flushTask = nil
            lastFlush = .now
            flush()
        }
    }

    // MARK: - Events

    nonisolated static func wants(_ event: XMPPEvent, owner: BareJID, chatJID: String) -> Bool {
        guard event.account == owner else { return false }
        switch event.kind {
        case .connectionState(.ready):
            return true

        case .messageReaders(let moved):
            return RoomAddress.sameChat(moved.jid ?? "", chatJID)

        case .messageCleared(let jid):
            return jid.isEmpty || RoomAddress.sameChat(jid, chatJID)

        default:
            return false
        }
    }

    /// One event for this chat (`wants` picked it).
    func handle(_ kind: XMPPEventKind) {
        switch kind {
        case .messageReaders(let moved):
            guard let reader = Self.reader(moved) else { return }
            if refreshing != nil { pending.append(reader) }
            guard latest != nil, !isOurs(reader) else { return }
            if let held = latest?[reader.reader], held.timestamp > reader.timestamp { return }
            latest?[reader.reader] = resolve(reader)
            flushSoon()

        case .connectionState(.ready), .messageCleared:
            refresh()

        default:
            break
        }
    }

    // MARK: - The rules

    /// The reader an event tells of; `nil` for one naming nobody.
    nonisolated static func reader(_ moved: TackyTypes.MessageReadersEvent) -> TackyTypes.MessageReader? {
        guard let key = moved.reader, !key.isEmpty else { return nil }
        return TackyTypes.MessageReader(
            nick: moved.nick ?? "",
            readAt: moved.readAt ?? 0,
            reader: key,
            realJid: moved.realJid ?? "",
            timestamp: moved.timestamp ?? 0
        )
    }

    /// `list` with `moved` in its reader's place: one entry per reader, at
    /// the further of the two read points (an answer may be newer than a
    /// move told while it was out).
    nonisolated static func merged(_ list: [TackyTypes.MessageReader], with moved: TackyTypes.MessageReader) -> [TackyTypes.MessageReader] {
        if let held = list.first(where: { $0.reader == moved.reader }), held.timestamp > moved.timestamp { return list }
        return [moved] + list.filter { $0.reader != moved.reader }
    }

    /// Newest read first, as libtacky answers; equal stamps by name, so
    /// a redraw never shuffles them.
    nonisolated static func sorted(_ list: [ChatRoomReader]) -> [ChatRoomReader] {
        list.sorted { $0.timestamp != $1.timestamp ? $0.timestamp > $1.timestamp : $0.name < $1.name }
    }

    /// Who read the message at `timestamp`: every reader whose read point
    /// is at or past it (state/readers.ts `readersOf`).
    nonisolated static func readBy(_ list: [ChatRoomReader]?, timestamp: Int64) -> ChatReadBy {
        guard let list, timestamp > 0 else { return .none }
        // newest first (`sorted`), so they are its first few
        var low = 0
        var high = list.count
        while low < high {
            let middle = (low + high) / 2
            if list[middle].timestamp >= timestamp { low = middle + 1 } else { high = middle }
        }
        return low == 0 ? .none : ChatReadBy(first: low, of: list)
    }

    /// The nick, else the real JID, else libtacky's key (chat-view.ts `#readBy`).
    nonisolated static func plainName(_ reader: TackyTypes.MessageReader) -> String {
        if !reader.nick.isEmpty { return reader.nick }
        if !reader.realJid.isEmpty { return reader.realJid }
        return reader.reader
    }

    /// libtacky counts none of our own markers; a marker from another of
    /// our devices, should an older backend pass one, is no reader either.
    private func isOurs(_ reader: TackyTypes.MessageReader) -> Bool {
        !reader.realJid.isEmpty && reader.realJid.lowercased() == owner.rawValue
    }

    private func resolve(_ reader: TackyTypes.MessageReader) -> ChatRoomReader {
        ChatRoomReader(
            reader: reader.reader,
            name: name(reader),
            timestamp: reader.timestamp,
            nick: reader.nick,
            realJid: reader.realJid,
            readAt: reader.readAt
        )
    }
}

/// One person of our message's seen list: a reader, with the reactions they gave it, or someone who reacted and
/// sent no read marker (Telegram's seen-by list, ReactionListContextMenuContent `mergedItems`).
struct ChatSeenEntry: Equatable, Sendable, Identifiable {
    let reader: ChatRoomReader
    /// a read marker of theirs covers the message; `false` for one who only reacted
    let didRead: Bool
    /// their reactions, as the bubble orders its kinds
    var reactions: [String] = []
    /// one of them came in the clear on an encrypted message
    var isUnsealed = false

    var id: String { reader.reader }
}

/// Who saw our message, for its menu's views line and the list it opens: its readers and its reactors as one list,
/// matched by the bare JID in a 1:1 chat and by the nick in a room, the nick being all libtacky names a room's
/// reactor by (`Reaction.reactors`, the sender's resource). Those who reacted come first, then those who only read,
/// each part newest read first and one with no read marker last (Telegram's order). Worked out as the menu opens,
/// never per row.
struct ChatSeenBy: Equatable, Sendable {
    let entries: [ChatSeenEntry]

    static let none = ChatSeenBy(entries: [])

    var count: Int { entries.count }
    var isEmpty: Bool { entries.isEmpty }
    /// The few whose faces the views line shows, the reactors first.
    var faces: [ChatRoomReader] { entries.prefix(ChatReadBy.faceLimit).map(\.reader) }
    var title: String { ChatReadBy.title(count: count) }
    var views: String { ChatReadBy.views(count: count) }

    /// `readBy` with the reactions `kinds` tell: `isRoom` picks the key, `isOurs` drops our own reactions (we are
    /// no reader of ours), `name` names a reactor who sent no read marker.
    static func merged(
        _ readBy: ChatReadBy,
        kinds: [ChatReactionKind],
        isRoom: Bool,
        isOurs: (String) -> Bool,
        name: (String) -> String
    ) -> ChatSeenBy {
        // each reactor's emojis in the kinds' order, and the reactors in the order they first come
        var given: [String: [String]] = [:]
        var reactors: [(key: String, label: String)] = []
        let unsealed = Set(kinds.flatMap(\.unsealed).map { Self.key(ofReactor: $0, isRoom: isRoom) })
        for kind in kinds {
            for label in kind.reactors where !label.isEmpty && !isOurs(label) {
                let key = Self.key(ofReactor: label, isRoom: isRoom)
                if given[key] == nil { reactors.append((key, label)) }
                if !given[key, default: []].contains(kind.emoji) { given[key, default: []].append(kind.emoji) }
            }
        }
        var reacted: [ChatSeenEntry] = []
        var read: [ChatSeenEntry] = []
        var matched = Set<String>()
        for reader in readBy.readers {
            let key = Self.key(of: reader, isRoom: isRoom)
            if let key, let emojis = given[key], !matched.contains(key) {
                matched.insert(key)
                reacted.append(ChatSeenEntry(reader: reader, didRead: true, reactions: emojis, isUnsealed: unsealed.contains(key)))
            } else {
                read.append(ChatSeenEntry(reader: reader, didRead: true))
            }
        }
        for reactor in reactors where !matched.contains(reactor.key) {
            reacted.append(ChatSeenEntry(
                reader: Self.reader(reactor.label, key: reactor.key, isRoom: isRoom, name: name), didRead: false,
                reactions: given[reactor.key] ?? [], isUnsealed: unsealed.contains(reactor.key)
            ))
        }
        return ChatSeenBy(entries: reacted + read)
    }

    /// A reader's key against a reactor's: the nick in a room, the bare JID in a 1:1 chat; `nil` with neither.
    static func key(of reader: ChatRoomReader, isRoom: Bool) -> String? {
        if isRoom {
            if !reader.nick.isEmpty { return reader.nick }
            return reader.reader.hasPrefix("nick:") ? String(reader.reader.dropFirst(5)) : nil
        }
        let jid = reader.realJid.isEmpty && reader.reader.hasPrefix("jid:") ? String(reader.reader.dropFirst(4)) : reader.realJid
        let bare = Self.bare(jid)
        return bare.isEmpty ? nil : bare
    }

    static func key(ofReactor label: String, isRoom: Bool) -> String {
        isRoom ? label : bare(label)
    }

    /// One who reacted and sent no read marker, as a reader with no read point.
    private static func reader(_ label: String, key: String, isRoom: Bool, name: (String) -> String) -> ChatRoomReader {
        isRoom
            ? ChatRoomReader(reader: "nick:" + key, name: name(label), timestamp: 0, nick: key)
            : ChatRoomReader(reader: "jid:" + key, name: name(label), timestamp: 0, realJid: key)
    }

    private static func bare(_ jid: String) -> String {
        (jid.split(separator: "/", maxSplits: 1).first.map(String.init) ?? "").lowercased()
    }
}
