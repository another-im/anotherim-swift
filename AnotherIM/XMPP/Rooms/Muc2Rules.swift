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
    /// The longest slug a service takes when its policy does not say (muc2-0 §5.1).
    static let slugMax = 32

    // MARK: - Channels

    /// A room's channels in its list's order: by their category's first
    /// place, then position, then name (`channelOrder`).
    static func channelOrder(_ channels: [TackyTypes.MuxChannel]) -> [TackyTypes.MuxChannel] {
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
    static func sections(_ channels: [TackyTypes.MuxChannel]) -> [(category: String, channels: [TackyTypes.MuxChannel])] {
        var out: [(category: String, channels: [TackyTypes.MuxChannel])] = []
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
    static func channelName(rowName: String, jid: String, roomName: String, channel: TackyTypes.MuxChannel? = nil) -> String {
        if let name = channel?.name, !name.isEmpty { return name }
        let lead = "\(roomName) · "
        if !roomName.isEmpty, rowName.hasPrefix(lead) { return String(rowName.dropFirst(lead.count)) }
        if !rowName.isEmpty { return rowName }
        let local = JIDText.localpart(RoomAddress.room(jid))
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

    /// How long to wait before asking the service about the link in the field, which counts the tries: not at all for one
    /// that came whole (a paste), until the typing stops for one typed by hand; nil for no link.
    static func previewPause(from old: String, to new: String) -> Duration? {
        guard tokenOfLink(new) != nil else { return nil }
        return new.count - old.count > 1 ? .zero : .seconds(1)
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

    /// an invitation is to the room itself or to a channel of it, `room.channel@service`
    static func isJoined(through room: String, invited: String) -> Bool {
        guard invited != room else { return true }
        guard JIDText.domain(invited) == JIDText.domain(room), let dot = invited.firstIndex(of: ".") else { return false }
        return invited[..<dot] == room.prefix { $0 != "@" }
    }

    // MARK: - Encryption asked for

    /// On a service: its text channels can be made without encryption (mux-0 §6.3).
    static let clearFeature = "https://ns.another.im/mux/clear/0"

    /// Whether a new room's encryption is asked for: a private group or a team, kept to those let in, on a service
    /// that can encrypt its lobby (`lobbyEncryptable`).
    static func isLobbyEncryptable(_ policy: TackyTypes.MuxPolicy?, template: String, joinModel: String, isPublic: Bool) -> Bool {
        policy?.encryptedLobby == true && ["private-group", "team"].contains(template) && joinModel != "open" && !isPublic
    }

    /// What was made where the service made another mode than asked for: libtacky refuses with
    /// `mode_mismatch\n<jid>\n<encryption>`, and the room or the channel exists (`modeMismatch`).
    static func madeOtherwise(_ error: any Error) -> (jid: String, encryption: String)? {
        let lines = ErrorText.message(error).components(separatedBy: "\n")
        guard lines.count >= 3, lines[0].hasSuffix("mode_mismatch") else { return nil }
        return (RoomAddress.room(lines[1]), lines[2])
    }
}

/// A room or a channel made, but not with the encryption asked for (`omemo` or `none`; else nobody could say).
enum Muc2MadeOtherwise: LocalizedError, Equatable {
    case room(String, encryption: String)
    case channel(encryption: String)

    var errorDescription: String? {
        switch self {
        case .room(_, "omemo"): String(localized: "Muc2.made.room.encrypted", defaultValue: "The room was made, but it is encrypted")
        case .room(_, "none"): String(localized: "Muc2.made.room.clear", defaultValue: "The room was made, but it is not encrypted")
        case .room: String(localized: "Muc2.made.room.unknown", defaultValue: "The room was made, but the server didn’t say whether it is encrypted")

        case .channel("omemo"), .channel("megolm"):
            String(localized: "Muc2.made.channel.encrypted", defaultValue: "The channel was made, but it is encrypted")

        case .channel: String(localized: "Muc2.made.channel.unknown", defaultValue: "The channel was made, but the server didn’t say whether it is encrypted")
        }
    }
}

// MARK: - The chat list's grouping

/// A MUC2 room's one row in the chat list, its channels rolled up onto it (`Muc2Head`).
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
    /// The channel row whose message is the newest: the preview's.
    let newest: ChatListItem
    /// That channel's name, before the preview; "" for the lobby.
    let from: String

    var id: String { "\(owner.rawValue)|muc2|\(room)" }
}

/// One line of the chat list once rooms are grouped.
enum Muc2ListItem: Equatable, Identifiable, Sendable {
    case row(ChatListItem)
    case head(Muc2Head)

    var id: String {
        switch self {
        case .row(let item): return item.id
        case .head(let head): return head.id
        }
    }
}

extension Muc2Rules {
    /// What the list asks of the rooms it groups, all keyed by the room's
    /// lower-case JID (Muc2Store answers it).
    struct GroupingSource {
        var name: @MainActor (String, [ChatListItem]) -> String = { room, _ in room }
        var muted: @MainActor (ChatListItem) -> Bool = { _ in false }
        /// The room's channels when read.
        var channels: @MainActor (String) -> [TackyTypes.MuxChannel]? = { _ in nil }
    }

    /// Whether a row goes onto its room's: a MUC2 channel that is not
    /// pinned (a pin keeps its own place) (`grouped`), nor an invitation,
    /// which is answered on its own row.
    static func isGrouped(_ item: ChatListItem) -> Bool {
        item.entry.isMuc2 && item.entry.pinned == 0 && !item.entry.invited
    }

    /// The rows with each MUC2 room of an account one row where the room's
    /// first (the most recent) stood: the newest message across its
    /// channels, from which channel, and their unread (`roomRows`).
    @MainActor
    static func group(_ rows: [ChatListItem], source: (BareJID) -> GroupingSource) -> [Muc2ListItem] {
        struct Key: Hashable {
            let owner: BareJID
            let room: String

            init(_ item: ChatListItem) {
                owner = item.owner
                room = RoomAddress.room(item.entry.muc2Room)
            }
        }
        var groups: [Key: [ChatListItem]] = [:]
        for row in rows where isGrouped(row) {
            groups[Key(row), default: []].append(row)
        }
        guard !groups.isEmpty else { return rows.map { .row($0) } }
        var out: [Muc2ListItem] = []
        var done: Set<Key> = []
        for row in rows {
            guard isGrouped(row) else {
                out.append(.row(row))
                continue
            }
            let key = Key(row)
            guard done.insert(key).inserted, let members = groups[key] else { continue }
            let room = key.room
            let source = source(row.owner)
            let newest = members.max { $0.entry.lastActivity < $1.entry.lastActivity } ?? row
            let loud = members.filter { !source.muted($0) }
            let name = source.name(room, members)
            out.append(.head(Muc2Head(
                owner: row.owner,
                room: room,
                name: name,
                unread: loud.reduce(0) { $0 + $1.entry.unread },
                mentions: loud.reduce(0) { $0 + $1.entry.unreadMentions },
                mutedUnread: members.filter { source.muted($0) }.reduce(0) { $0 + $1.entry.unread },
                newest: newest,
                from: channelName(newest, room: room, roomName: name, channels: source.channels(room))
            )))
        }
        return out
    }

    /// A channel's name for the room's row: the room's list's, else its
    /// row's name past "Room · "; "" for the lobby.
    static func channelName(_ item: ChatListItem, room: String, roomName: String, channels: [TackyTypes.MuxChannel]?) -> String {
        let jid = item.entry.bareJID.lowercased()
        guard jid != room else { return "" }
        if let name = channels?.first(where: { RoomAddress.room($0.jid) == jid })?.name, !name.isEmpty { return name }
        let shown = item.displayName
        if shown.hasPrefix(roomName + " · ") { return String(shown.dropFirst(roomName.count + 3)) }
        return shown.components(separatedBy: " · ").last ?? shown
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
    /// `no-e2ee`: libtacky 1.5 joins no voice channel whose media is not encrypted.
    static func voiceWarning(code: String) -> String? {
        switch code {
        case "not-member": return String(localized: "Muc2.voice.warning.notMember", defaultValue: "Join the room first")
        case "banned": return String(localized: "Muc2.voice.warning.banned", defaultValue: "You are banned from this voice channel")
        case "channel-full": return String(localized: "Muc2.voice.warning.full", defaultValue: "The voice channel is full")
        case "sfu-down": return String(localized: "Muc2.voice.warning.sfuDown", defaultValue: "Voice is unavailable right now")
        case "resource-constraint": return String(localized: "Muc2.voice.warning.tooMany", defaultValue: "Too many tries, wait a minute")
        case "no-e2ee": return String(localized: "Muc2.voice.warning.noE2ee", defaultValue: "This voice channel is not encrypted. An admin can turn encryption on")
        default: return nil
        }
    }
}

extension ChatEntry {
    /// A room's channel, the lobby included (anotherim-js `isMuc2`).
    var isMuc2: Bool {
        !muc2Room.isEmpty
    }

    /// The room's lobby: the channel whose JID is the room's (`isLobby`).
    var isMuc2Lobby: Bool {
        isMuc2 && bareJID.lowercased() == ChatEntry.stripJoin(muc2Room).lowercased()
    }

    /// Marked as not encrypted (omemo-room.ts `isClearRoom`): a channel made so, or a lobby in the clear where encryption
    /// could be on and is not; nobody takes an open or anonymous one for encrypted.
    func isClear(omemo: TackyTypes.OmemoRoomStatus?) -> Bool {
        guard isMuc2, muxEncryption == "none" else { return false }
        return !isMuc2Lobby || RoomPresentation.encryptionIndicator(omemo) == .disabledByUser
    }
}
