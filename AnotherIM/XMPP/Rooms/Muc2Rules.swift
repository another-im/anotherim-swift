import Foundation

// The rules of MUC2 rooms as the app shows them, pure and testable: a
// room's channels in its order, the chat list's grouping of a room's
// channels under one head row, an invite link's token, a slug made from a
// name, a knock told from a refusal, and who is in a voice channel. Each is
// anotherim-js's rule of the same name (ui/src/protocol/muc2.ts,
// ui/src/state/muc2.ts, ui/src/state/muc2-voice.ts), kept rule for rule.
//
// Written blind on 2026-11-23 (TACKY-MIGRATION.md §10).

enum Muc2Rules {
    static let namespace = "https://ns.another.im/muc2/0"
    static let voiceNamespace = "https://ns.another.im/muc2/voice/0"
    static let joinModels = ["open", "knock", "invite", "closed"]
    static let templates = ["private-group", "team", "community"]
    /// The longest slug a service takes when its policy does not say (muc2-0 §5.1).
    static let slugMax = 32

    // MARK: - Channels

    /// A room's channels in its list's order: by their category's first
    /// place, then position, then name (`channelOrder`).
    static func channelOrder(_ channels: [TackyTypes.Muc2Channel]) -> [TackyTypes.Muc2Channel] {
        var categoryAt: [String: Int] = [:]
        for channel in channels.sorted(by: { ($0.position ?? 0) < ($1.position ?? 0) }) {
            let key = channel.category ?? ""
            if categoryAt[key] == nil { categoryAt[key] = channel.position ?? 0 }
        }
        return channels.enumerated().sorted { lhs, rhs in
            let (left, right) = (lhs.element, rhs.element)
            let leftCategory = categoryAt[left.category ?? ""] ?? 0
            let rightCategory = categoryAt[right.category ?? ""] ?? 0
            if leftCategory != rightCategory { return leftCategory < rightCategory }
            if (left.position ?? 0) != (right.position ?? 0) { return (left.position ?? 0) < (right.position ?? 0) }
            let (leftName, rightName) = (left.name ?? left.jid, right.name ?? right.jid)
            if leftName != rightName { return leftName.localizedCompare(rightName) == .orderedAscending }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }

    /// The channels under their headings, in order: one section per
    /// category, the unnamed one ("") first where it comes first.
    static func sections(_ channels: [TackyTypes.Muc2Channel]) -> [(category: String, channels: [TackyTypes.Muc2Channel])] {
        var out: [(category: String, channels: [TackyTypes.Muc2Channel])] = []
        for channel in channelOrder(channels) {
            let category = channel.category ?? ""
            if let last = out.indices.last, out[last].category == category {
                out[last].channels.append(channel)
            } else {
                out.append((category, [channel]))
            }
        }
        return out
    }

    /// A channel's own name under its room: the room's list's, else the
    /// row's with the room's "Room · " taken off (`channelName`).
    static func channelName(rowName: String, jid: String, roomName: String, channel: TackyTypes.Muc2Channel? = nil) -> String {
        if let name = channel?.name, !name.isEmpty { return name }
        let lead = "\(roomName) · "
        if !roomName.isEmpty, rowName.hasPrefix(lead) { return String(rowName.dropFirst(lead.count)) }
        if !rowName.isEmpty { return rowName }
        let local = RoomAddress.room(jid).split(separator: "@").first.map(String.init) ?? jid
        return local.split(separator: ".").last.map(String.init) ?? local
    }

    // MARK: - Links, slugs, knocks

    /// The room and token an invite link carries (`xmpp:ROOM?join;password=TOKEN`,
    /// XEP-0488's shape, also inside an https landing page's fragment).
    static func tokenOfLink(_ text: String) -> (room: String, token: String)? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let pattern = #"^(?:https?://[^#]*#)?xmpp:([^?#\s]+)\?join;(?:[^;]*;)*?password=([^;&\s]+)"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
              let roomRange = Range(match.range(at: 1), in: trimmed),
              let tokenRange = Range(match.range(at: 2), in: trimmed),
              let room = String(trimmed[roomRange]).removingPercentEncoding,
              let token = String(trimmed[tokenRange]).removingPercentEncoding
        else { return nil }
        return (String(room.split(separator: "/", maxSplits: 1).first ?? Substring(room)), token)
    }

    private static let cyrillic: [Character: String] = [
        "а": "a", "б": "b", "в": "v", "г": "g", "ґ": "g", "д": "d", "е": "e", "ё": "e", "є": "ye", "ж": "zh", "з": "z",
        "и": "i", "і": "i", "ї": "yi", "й": "y", "к": "k", "л": "l", "м": "m", "н": "n", "о": "o", "п": "p", "р": "r",
        "с": "s", "т": "t", "у": "u", "ў": "u", "ф": "f", "х": "kh", "ц": "ts", "ч": "ch", "ш": "sh", "щ": "shch",
        "ъ": "", "ы": "y", "ь": "", "э": "e", "ю": "yu", "я": "ya"
    ]

    private static let letters: ClosedRange<Unicode.Scalar> = "a"..."z"
    private static let digits: ClosedRange<Unicode.Scalar> = "0"..."9"

    /// A slug from a name (`[a-z0-9_-]{1,max}`, muc2-0 §3): lower case,
    /// Cyrillic in Latin, accents off, every run of anything else one `-`,
    /// trimmed to `max`; "" when nothing is left (`slugOf`).
    static func slug(of name: String, max: Int = slugMax) -> String {
        // Cyrillic first: a decomposition would take й and ё apart.
        let latin = name.lowercased().map { cyrillic[$0] ?? String($0) }.joined()
        let plain = latin.folding(options: [.diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        var out = ""
        var dash = false
        for scalar in plain.unicodeScalars {
            if letters.contains(scalar) || digits.contains(scalar) || scalar == "_" || scalar == "-" {
                out.unicodeScalars.append(scalar)
                dash = false
            } else if !dash {
                out.append("-")
                dash = true
            }
        }
        let trimmed = out.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return String(trimmed.prefix(max)).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    }

    /// A knock filed (muc2-0 §8): refused with registration-required and
    /// the service's approval-required; a bare registration-required is a
    /// room that wants registering, no request filed (`isKnock`).
    static func isKnock(condition: String, app: String) -> Bool {
        condition == "registration-required" && app == "approval-required"
    }
}

// MARK: - The chat list's grouping

/// A MUC2 room's head row in the chat list, over its channels (`Muc2Head`).
struct Muc2Head: Equatable, Identifiable, Sendable {
    let owner: BareJID
    /// The room's JID, lower case.
    let room: String
    let name: String
    /// Unread in the channels that are not muted.
    let unread: Int
    let mentions: Int
    /// Unread in the muted channels: drawn muted when nothing else is.
    let mutedUnread: Int
    /// The room's channel count when known, else the rows grouped.
    let channels: Int
    let lastActivity: Int64
    let collapsed: Bool

    var id: String { "\(owner.rawValue)|muc2|\(room)" }
}

/// A channel of a room we are in that the list has no row for (never
/// joined, or a voice channel): drawn dimmed under its room (`Muc2Ghost`).
struct Muc2Ghost: Equatable, Identifiable, Sendable {
    let owner: BareJID
    let room: String
    /// The channel's JID, lower case.
    let jid: String
    let name: String
    /// `text`, `voice`, `feed`, or a kind this version does not know.
    let kind: String

    var id: String { "\(owner.rawValue)|ghost|\(jid)" }
}

/// One line of the chat list once rooms are grouped.
enum Muc2ListItem: Equatable, Identifiable, Sendable {
    /// A chat row; `inRoom` for a channel drawn under its room's head.
    case row(ChatListItem, inRoom: Bool)
    case head(Muc2Head)
    case ghost(Muc2Ghost)

    var id: String {
        switch self {
        case .row(let item, _): return item.id
        case .head(let head): return head.id
        case .ghost(let ghost): return ghost.id
        }
    }
}

extension Muc2Rules {
    /// What the list asks of the rooms it groups, all keyed by the room's
    /// lower-case JID (Muc2Store answers it).
    struct GroupingSource {
        var collapsed: @MainActor (String) -> Bool = { _ in false }
        var name: @MainActor (String, [ChatListItem]) -> String = { room, _ in room }
        /// The channel JIDs in the room's order, lower case; nil while unread.
        var order: @MainActor (String) -> [String]? = { _ in nil }
        var muted: @MainActor (ChatListItem) -> Bool = { _ in false }
        var total: @MainActor (String) -> Int? = { _ in nil }
        /// The room's channels when read and we are a member, for the ghosts.
        var channels: @MainActor (String) -> [TackyTypes.Muc2Channel]? = { _ in nil }
    }

    /// A line of a room's group with where it goes.
    private struct Placed {
        let place: Int
        let index: Int
        let line: Muc2ListItem
    }

    /// Whether a row goes under its room: a MUC2 channel that is not
    /// pinned (a pin keeps its own place) (`grouped`).
    static func isGrouped(_ item: ChatListItem) -> Bool {
        item.entry.isMuc2 && item.entry.pinned == 0
    }

    /// One account's rows with each MUC2 room's channels under one head,
    /// where the room's first row (the most recent) stood: the head, then
    /// the lobby and the channels in the room's order, the ones not in the
    /// list among them as ghosts, unless collapsed (`groupRooms`).
    @MainActor
    static func group(_ rows: [ChatListItem], owner: BareJID, source: GroupingSource) -> [Muc2ListItem] {
        let roomOf = { (item: ChatListItem) in RoomAddress.room(item.entry.muc2Room) }
        var groups: [String: [ChatListItem]] = [:]
        for row in rows where isGrouped(row) {
            groups[roomOf(row), default: []].append(row)
        }
        guard !groups.isEmpty else { return rows.map { .row($0, inRoom: false) } }
        var out: [Muc2ListItem] = []
        var done: Set<String> = []
        for row in rows {
            guard isGrouped(row) else {
                out.append(.row(row, inRoom: false))
                continue
            }
            let room = roomOf(row)
            guard done.insert(room).inserted, let members = groups[room] else { continue }
            let order = source.order(room)
            let place = { (jid: String) -> Int in
                if jid == room { return -1 }
                return order?.firstIndex(of: jid) ?? Int.max
            }
            let sorted = members.enumerated().sorted { lhs, rhs in
                let leftPlace = place(lhs.element.entry.bareJID.lowercased())
                let rightPlace = place(rhs.element.entry.bareJID.lowercased())
                if leftPlace != rightPlace { return leftPlace < rightPlace }
                let (leftName, rightName) = (lhs.element.displayName, rhs.element.displayName)
                if leftName != rightName { return leftName.localizedCompare(rightName) == .orderedAscending }
                return lhs.offset < rhs.offset
            }.map(\.element)
            let loud = members.filter { !source.muted($0) }
            let collapsed = source.collapsed(room)
            out.append(.head(Muc2Head(
                owner: owner,
                room: room,
                name: source.name(room, members),
                unread: loud.reduce(0) { $0 + $1.entry.unread },
                mentions: loud.reduce(0) { $0 + $1.entry.unreadMentions },
                mutedUnread: members.filter { source.muted($0) }.reduce(0) { $0 + $1.entry.unread },
                channels: source.total(room) ?? members.count,
                lastActivity: members.map(\.entry.lastActivity).max() ?? 0,
                collapsed: collapsed
            )))
            if collapsed { continue }
            let listed = Set(members.map { $0.entry.bareJID.lowercased() })
            let ghosts = (source.channels(room) ?? [])
                .filter { !listed.contains(RoomAddress.room($0.jid)) }
                .map { channel in
                    Muc2Ghost(
                        owner: owner, room: room, jid: RoomAddress.room(channel.jid),
                        name: (channel.name ?? "").isEmpty ? String(RoomAddress.room(channel.jid).split(separator: "@").first ?? "") : channel.name ?? "",
                        kind: channel.kind.isEmpty ? "text" : channel.kind
                    )
                }
            if ghosts.isEmpty {
                out.append(contentsOf: sorted.map { .row($0, inRoom: true) })
                continue
            }
            // The lobby first, then every channel in the room's order, the ones not joined among them.
            let lines = sorted.enumerated().map { Placed(place: place($0.element.entry.bareJID.lowercased()), index: $0.offset, line: .row($0.element, inRoom: true)) }
                + ghosts.enumerated().map { Placed(place: place($0.element.jid), index: sorted.count + $0.offset, line: .ghost($0.element)) }
            out.append(contentsOf: lines.sorted { ($0.place, $0.index) < ($1.place, $1.index) }.map(\.line))
        }
        return out
    }
}

// MARK: - Voice channels

/// One participant of a voice channel as the room page lists them (`VoiceOccupant`).
struct Muc2VoiceOccupant: Equatable, Identifiable, Sendable {
    let occupantID: String
    var nick: String
    /// Our own row (from the call's `voice` while we are in it).
    var isSelf = false
    var selfMute = false
    var selfDeaf = false
    var serverMute = false
    var serverDeaf = false
    var serverMuteCamera = false
    var serverMuteScreen = false
    var camera = false
    var screen = false
    var hand = false
    var speaker = false
    /// We watch their shared screen (a `<State>` row's `watching`).
    var watching = false
    /// Their watched screen's stream, as `<StreamWatch>` and the row name it; "" otherwise.
    var stream = ""

    var id: String { occupantID }

    /// Muted, by themselves or a moderator.
    var muted: Bool { selfMute || serverMute }
    /// Deafened, by themselves or a moderator.
    var deafened: Bool { selfDeaf || serverDeaf }

    /// A `watch` row or a `<State>` row's `voice`; nil without an occupant id (`occupantOf`).
    init?(_ voice: TackyTypes.GroupcallVoice?, nick: String = "") {
        guard let voice, !voice.occupantId.isEmpty else { return nil }
        occupantID = voice.occupantId
        self.nick = (voice.nick ?? "").isEmpty ? nick : voice.nick ?? ""
        selfMute = voice.selfMute
        selfDeaf = voice.selfDeaf
        serverMute = voice.serverMute
        serverDeaf = voice.serverDeaf
        serverMuteCamera = voice.serverMuteCamera ?? false
        serverMuteScreen = voice.serverMuteScreen ?? false
        camera = voice.camera
        screen = voice.screen
        hand = voice.hand
        speaker = voice.speaker
    }

    init(occupantID: String, nick: String) {
        self.occupantID = occupantID
        self.nick = nick
    }
}

extension Muc2Rules {
    /// Who is in a voice channel by a groupcall `<State>` of kind
    /// muc2voice: its participants' `voice` rows, and ours from the State's
    /// own `voice` while we are joining or live (its participants leave us
    /// out), named as the last list named our occupant id, else "You"
    /// (`occupantsOfState`).
    static func occupants(of state: TackyTypes.GroupcallStateEvent, before: [Muc2VoiceOccupant] = [], you: String) -> [Muc2VoiceOccupant] {
        var out: [Muc2VoiceOccupant] = []
        for participant in state.participants {
            if var row = Muc2VoiceOccupant(participant.voice, nick: participant.nick) {
                row.watching = participant.watching ?? false
                row.stream = row.watching ? participant.screen ?? "" : ""
                out.append(row)
            } else if let id = participant.occupantId, !id.isEmpty {
                out.append(Muc2VoiceOccupant(occupantID: id, nick: participant.nick))
            }
        }
        if state.phase == "joining" || state.phase == "live", var mine = Muc2VoiceOccupant(state.voice),
           !out.contains(where: { $0.occupantID == mine.occupantID }) {
            let known = before.first { $0.occupantID == mine.occupantID }?.nick ?? ""
            mine.nick = !mine.nick.isEmpty ? mine.nick : (!known.isEmpty ? known : you)
            mine.isSelf = true
            out.append(mine)
        }
        return out
    }

    /// A voice call's `<Warning>` code in the app's words; nil to show libtacky's own (`voiceWarningText`).
    static func voiceWarning(code: String) -> String? {
        switch code {
        case "not-member": return String(localized: "Muc2.voice.warning.notMember", defaultValue: "Join the room first")
        case "banned": return String(localized: "Muc2.voice.warning.banned", defaultValue: "You are banned from this voice channel")
        case "channel-full": return String(localized: "Muc2.voice.warning.full", defaultValue: "The voice channel is full")
        case "sfu-down": return String(localized: "Muc2.voice.warning.sfuDown", defaultValue: "Voice is unavailable right now")
        case "resource-constraint": return String(localized: "Muc2.voice.warning.tooMany", defaultValue: "Too many tries, wait a minute")
        default: return nil
        }
    }
}
