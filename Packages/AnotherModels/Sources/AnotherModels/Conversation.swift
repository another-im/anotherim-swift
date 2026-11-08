import Foundation

// The open chat's models: what a transcript row carries beyond the chat
// list's preview, the events that change the window, and the client the
// conversation screen calls.

/// XEP-0393 styling as libtacky parsed it (`styled`): blocks of runs.
public indirect enum StyledBlock: Hashable, Sendable {
    /// One line of runs; empty for an empty line.
    case plain([StyledRun])
    /// A quote, its blocks parsed again (quotes nest).
    case quote([StyledBlock])
    /// The lines between ``` fences, unstyled.
    case pre(String)
}

public struct StyledRun: Hashable, Sendable {
    public enum Style: String, Hashable, Sendable {
        case bold, italic, strike, mono
    }

    public var text: String
    public var styles: Set<Style>
    /// A directive character (`*`, `_`…): drawn dimmed, as the XEP suggests.
    public var marker: Bool

    public init(text: String, styles: Set<Style> = [], marker: Bool = false) {
        (self.text, self.styles, self.marker) = (text, styles, marker)
    }
}

/// A mention in the body: where (code points) and whom.
public struct Mention: Hashable, Sendable {
    public var range: Range<Int>
    /// The person's bare address, or a room occupant's `room/nick`; "" for a group mention.
    public var target: String

    public init(range: Range<Int>, target: String) {
        (self.range, self.target) = (range, target)
    }
}

/// A link's card, from what the sender attached (Tacky fetches nothing).
public struct LinkPreview: Hashable, Sendable {
    public var url: URL
    public var title: String
    public var summary: String
    public var site: String
    /// A small picture's bytes.
    public var image: Data?

    public init(url: URL, title: String = "", summary: String = "", site: String = "", image: Data? = nil) {
        (self.url, self.title, self.summary, self.site, self.image) = (url, title, summary, site, image)
    }
}

/// What the chat's header says and what the composer may do.
public struct ChatHeader: Hashable, Sendable {
    public enum Status: Hashable, Sendable {
        case presence(Presence)
        case lastSeen(Date)
        /// A room: how many are in it.
        case members(Int)
        case none
    }

    /// Why the composer is closed; nil when it is open.
    public enum Lock: Hashable, Sendable {
        case blocked
        case notJoined
        case readOnly
        case offline
    }

    public var title: String
    /// Beside a name nobody vouched for (a stranger's own): their address.
    public var address: String?
    public var isRoom: Bool
    public var isSelf: Bool
    public var status: Status
    /// OMEMO is on for the chat.
    public var encrypted: Bool
    public var lock: Lock?
    /// The chat can be called (a 1:1 with someone else).
    public var callable: Bool
    /// Room occupants by nick, for mentions; empty in a 1:1.
    public var members: [Occupant]
    /// The newest message the peer has read, for the "seen" eye.
    public var readUpTo: Int64?
    /// The last message we read in this chat when it opened, for "New messages".
    public var ownReadUpTo: Int64?
    /// The chat's pinned message, newest pin first.
    public var pinned: [PinnedMessage]
    /// A 1:1 with someone not in the roster: the banner offers to add or block.
    public var stranger: Bool
    /// Devices of the peer (or a member) whose keys wait for a decision.
    public var keysToReview: Bool
    /// Encryption is on and the peer announced no device: nothing can go out encrypted.
    public var noDevices = false
    /// A room we are out of: why, as far as the room said (with `lock` `.notJoined`).
    public var roomExit: RoomExit?
    /// A room's call going on now.
    public var roomCall: RoomCall?
    /// A room's topic; "" when it has none.
    public var subject = ""
    /// Disappearing messages (XEP-0466): the chat's timer in seconds, 0 when off.
    public var ephemeral = 0
    /// We may set the timer: a 1:1, or a room we moderate (a room takes it from no one else).
    public var canSetEphemeral = false

    /// Messages to this chat may be scheduled (`schedule supported`), up to `scheduleLimit` when it says.
    public var canSchedule = false
    public var scheduleLimit: Date?
    /// Our messages waiting for their time here (`schedule list`).
    public var scheduled = 0

    /// The timers offered: off, 5 minutes, an hour, 8 hours, a day, a week, 4 weeks (anotherim-js's).
    public static let ephemeralChoices = [0, 300, 3600, 28_800, 86_400, 604_800, 2_419_200]

    public init(
        title: String, isRoom: Bool = false, isSelf: Bool = false, status: Status = .none, encrypted: Bool = false,
        lock: Lock? = nil, callable: Bool = true, members: [Occupant] = [], readUpTo: Int64? = nil, ownReadUpTo: Int64? = nil,
        pinned: [PinnedMessage] = [], stranger: Bool = false, keysToReview: Bool = false
    ) {
        (self.title, self.isRoom, self.isSelf, self.status, self.encrypted, self.lock, self.callable, self.members) =
            (title, isRoom, isSelf, status, encrypted, lock, callable, members)
        (self.readUpTo, self.ownReadUpTo, self.pinned, self.stranger, self.keysToReview) = (readUpTo, ownReadUpTo, pinned, stranger, keysToReview)
    }
}

/// Why we are out of a room.
public enum RoomExit: Hashable, Sendable {
    /// We left, or never joined: nothing stands in the way.
    case left
    case kicked(by: String, reason: String)
    case banned(by: String, reason: String)
    case destroyed(reason: String)
    /// Our membership of a members-only room was taken away (status 321).
    case membershipRevoked
    /// The room became members-only and we are not one (322).
    case becameMembersOnly
    /// The service is shutting down (332).
    case serviceShutdown
    /// The room did not take us in.
    case refused(RoomRefusal)

    /// Nothing to rejoin after it: a ban, a room that is gone.
    public var isFinal: Bool {
        switch self {
        case .banned, .destroyed, .refused(.banned), .refused(.notFound): true
        default: false
        }
    }

    /// A room row's `room_state` and `room_reason`, when no event said more;
    /// nil while we are in or on the way.
    public init?(roomState: String, reason: String) {
        switch roomState.lowercased() {
        case "", "joined", "joining": return nil
        case "error": self = .refused(RoomRefusal(reason))
        default: self = .left
        }
    }

    /// A `muc Left` that the room did to us, by its XEP-0045 status codes;
    /// nil for our own leave and a technical removal (333: just rejoin).
    public init?(codes: [Int]) {
        if codes.contains(333) { return nil }
        if codes.contains(301) {
            self = .banned(by: "", reason: "")
        } else if codes.contains(307) {
            self = .kicked(by: "", reason: "")
        } else if codes.contains(321) {
            self = .membershipRevoked
        } else if codes.contains(322) {
            self = .becameMembersOnly
        } else if codes.contains(332) {
            self = .serviceShutdown
        } else {
            return nil
        }
    }
}

/// Why a room did not take us in, read off the words the backend reports
/// (`room_reason`, `muc Error`, a refused join): XEP-0045's conditions as
/// libtacky passes them through, and other servers' plain phrasings.
public enum RoomRefusal: Hashable, Sendable {
    /// `not-authorized`: a password, or a different one.
    case password
    /// `conflict`: someone in the room has the nick.
    case nickTaken
    /// `registration-required`.
    case membersOnly
    /// `forbidden`.
    case banned
    /// `item-not-found` / `gone`.
    case notFound
    /// `service-unavailable`: full, or taking nobody.
    case unavailable
    case timeout
    case notAllowed
    /// Anything else, in the backend's words.
    case other(String)

    public init(_ text: String) {
        // Whole words only: "full" is not in "successfully", "gone" not in "undergone".
        func has(_ words: String...) -> Bool { words.contains { Self.containsWord($0, in: text) } }
        if has("not-authorized", "password") {
            self = .password
        } else if has("conflict", "nickname is in use", "nick is in use", "already in use") {
            self = .nickTaken
        } else if has("registration-required", "members-only", "members only", "membership") {
            self = .membersOnly
        } else if has("forbidden", "banned", "outcast") {
            self = .banned
        } else if has("item-not-found", "gone", "does not exist", "not found") {
            self = .notFound
        } else if has("remote-server-timeout", "remote-server-not-found", "timeout", "timed out") {
            self = .timeout
        } else if has("service-unavailable", "maximum number", "full") {
            self = .unavailable
        } else if has("not-allowed") {
            self = .notAllowed
        } else {
            self = .other(text.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    static func containsWord(_ word: String, in text: String) -> Bool {
        func isWord(_ character: Character) -> Bool { character.isLetter || character.isNumber || character == "_" }
        var search = text.startIndex ..< text.endIndex
        while let found = text.range(of: word, options: [.caseInsensitive, .diacriticInsensitive], range: search) {
            let startOK = found.lowerBound == text.startIndex || !isWord(text[text.index(before: found.lowerBound)])
            let endOK = found.upperBound == text.endIndex || !isWord(text[found.upperBound])
            if startOK, endOK { return true }
            search = text.index(after: found.lowerBound) ..< text.endIndex
        }
        return false
    }
}

/// A room's call going on now.
public struct RoomCall: Hashable, Sendable {
    /// The call's own room, which `groupcall` methods take.
    public var room: String
    /// Who is in it, us included.
    public var count: Int
    /// We are in it (or on the way).
    public var joined: Bool

    public init(room: String, count: Int, joined: Bool) {
        (self.room, self.count, self.joined) = (room, count, joined)
    }
}

/// Something a room said that is no message: shown a moment, not stored.
public enum RoomNotice: Hashable, Sendable {
    case declined(who: String, reason: String)
    case callFailed(reason: String)
}

/// A message pinned to the top of a chat.
public struct PinnedMessage: Hashable, Sendable {
    public var key: Int64
    public var preview: MessagePreview
    /// Pinned for everyone in the chat (urn:tacky:pin:0), not only for us:
    /// the row's id, what unpinning it names; nil for our own pin alone.
    public var sharedID: String?
    public var shared: Bool { sharedID != nil }
    /// Pinned by us for ourselves (and our other devices).
    public var own: Bool

    public init(key: Int64, preview: MessagePreview, sharedID: String? = nil, own: Bool = true) {
        (self.key, self.preview, self.sharedID, self.own) = (key, preview, sharedID, own)
    }
}

/// The history requests of a window: one of each may be out at a time.
public enum HistoryDirection: String, Hashable, Sendable, CaseIterable {
    /// The newest page, on opening or back to the bottom.
    case initial
    case older
    case newer
    /// After a catch-up, from the newest row the store vouched for.
    case catchUp
    /// The newest page again, swapped in when it lands (the window stays on screen).
    case fresh
    case jump
}

/// Which page of a chat.
public enum HistoryPage: Hashable, Sendable {
    case latest
    case before(Int64)
    case after(Int64)
}

/// Where a jump goes.
public enum JumpTarget: Hashable, Sendable {
    /// A stored message by its stamp (a search hit).
    case key(Int64)
    /// The message a row answers.
    case reply(of: MessageItem)
}

/// A jump's answer: the page around the target, and the target's stamp
/// (nil when it was not found).
public struct JumpResult: Sendable {
    public var anchor: Int64?
    public var messages: [MessageItem]
    /// The page reaches the chat's oldest, or its newest, message.
    public var reachesOldest: Bool
    public var reachesNewest: Bool

    public init(anchor: Int64?, messages: [MessageItem], reachesOldest: Bool = false, reachesNewest: Bool = false) {
        (self.anchor, self.messages, self.reachesOldest, self.reachesNewest) = (anchor, messages, reachesOldest, reachesNewest)
    }
}

/// A row's delivery as an event moves it: the server's word and the peer's.
public struct DeliveryChange: Hashable, Sendable {
    public var server: String?
    public var remote: String?
    public var failReason: String?
    /// The failure is OMEMO's: it may go out unencrypted.
    public var encryptFailed: Bool
    /// The room's members it went to none of the devices of; nil when not told.
    public var leftOut: [String]?

    public init(server: String? = nil, remote: String? = nil, failReason: String? = nil, encryptFailed: Bool = false, leftOut: [String]? = nil) {
        (self.server, self.remote, self.failReason, self.encryptFailed, self.leftOut) = (server, remote, failReason, encryptFailed, leftOut)
    }

    /// The delivery after this change. The peer's receipts only move it
    /// forward; the server's word stands (a failure, or a retry going again).
    public func applied(to old: Delivery?) -> Delivery {
        let new = Delivery(server: server ?? "", remote: remote ?? "")
        guard let old, server == nil else { return new }
        if old == .failed { return old }
        return Delivery.rank(new) > Delivery.rank(old) ? new : old
    }
}

public extension Delivery {
    static func rank(_ delivery: Delivery) -> Int {
        switch delivery {
        case .failed: 0
        case .sending: 1
        case .sent: 2
        case .delivered: 3
        case .read: 4
        }
    }
}

/// What happened to the open chat.
public enum ConversationEvent: Hashable, Sendable {
    case new(MessageItem)
    /// The whole row again (an edit, a caption, a file's source arriving).
    case edited(MessageItem)
    case removed(Int64)
    /// Rows deleted from this device (`message delete`), by their row ids.
    case deleted([String])
    case delivery(Int64, DeliveryChange)
    case reactions(Int64, [Reaction])
    /// A pending send stored under a new stamp.
    case confirmed(Int64, newKey: Int64, DeliveryChange)
    case retracted(Int64)
    /// The chat's newest stored message.
    case tail(Int64)
    case catchUpStarted
    /// `ofChat`: this chat's own bracket closed, not the account's.
    case catchUpDone(stored: Int, ofChat: Bool)
    case online(Bool)
    /// Someone's typing state: `nick` in a room, nil in a 1:1.
    case chatState(nick: String?, state: String)
    /// The header changed (presence, members, blocking, encryption).
    case header(ChatHeader)
    /// The peer read up to here.
    case peerRead(Int64)
    case cleared
    case roomNotice(RoomNotice)
}

/// An attachment's bytes on this device.
public enum MediaState: Hashable, Sendable {
    case remote
    case loading(Double)
    /// The file, and a small picture of it when one was made.
    case loaded(file: URL, preview: URL?)
    case failed(String)
}

/// A file going out.
public struct OutgoingFile: Identifiable, Hashable, Sendable {
    public var id: String
    public var url: URL
    public var name: String
    public var mime: String
    public var size: Int64

    public init(id: String = UUID().uuidString, url: URL, name: String, mime: String, size: Int64) {
        (self.id, self.url, self.name, self.mime, self.size) = (id, url, name, mime, size)
    }
}

/// A message going out.
public struct OutgoingText: Hashable, Sendable {
    public var text: String
    public var reply: Int64?
    /// Nicks or addresses the text names (`@nick`), with their place.
    public var mentions: [Mention]
    /// The other end announces it without a sound.
    public var silent: Bool
    /// false: no preview of its link goes with it (the composer's cross).
    public var linkPreview = true
    /// Sent then by the chat's scheduler, not now.
    public var at: Date?

    public init(text: String, reply: Int64? = nil, mentions: [Mention] = [], silent: Bool = false) {
        (self.text, self.reply, self.mentions, self.silent) = (text, reply, mentions, silent)
    }
}

/// A sticker pack (XEP-0449): the account's own, or one of the server's catalogue.
public struct StickerPack: Identifiable, Hashable, Sendable {
    public struct Sticker: Identifiable, Hashable, Sendable {
        public var id: String
        /// Its text, often an emoji.
        public var name: String
        public var url: URL?

        public init(id: String, name: String = "", url: URL? = nil) { (self.id, self.name, self.url) = (id, name, url) }
    }

    public var id: String
    public var name: String
    public var summary: String
    public var stickers: [Sticker]
    /// The account holds it.
    public var held: Bool
    /// Where it is imported from; "" for none.
    public var uri: String

    public init(id: String, name: String, summary: String = "", stickers: [Sticker] = [], held: Bool = true, uri: String = "") {
        (self.id, self.name, self.summary, self.stickers, self.held, self.uri) = (id, name, summary, stickers, held, uri)
    }
}

/// A message of ours waiting for its time (urn:tacky:schedule:0).
public struct ScheduledMessage: Identifiable, Hashable, Sendable {
    public var id: Int64 { key }
    public var key: Int64
    public var preview: MessagePreview
    public var date: Date
    /// The scheduler's refusal; nil while it waits.
    public var failed: String?

    public init(key: Int64, preview: MessagePreview, date: Date, failed: String? = nil) {
        (self.key, self.preview, self.date, self.failed) = (key, preview, date, failed)
    }
}

/// One earlier form of an edited message.
public struct Revision: Hashable, Sendable {
    public var date: Date
    public var body: String

    public init(date: Date, body: String) {
        (self.date, self.body) = (date, body)
    }
}

/// The open chat, as the conversation screen needs it.
public struct ConversationClient: Sendable {
    public var header: @MainActor @Sendable (_ chat: ChatID) async -> ChatHeader
    public var history: @MainActor @Sendable (_ chat: ChatID, _ page: HistoryPage, _ direction: HistoryDirection) async throws -> [MessageItem]
    public var jump: @MainActor @Sendable (_ chat: ChatID, _ target: JumpTarget) async throws -> JumpResult
    /// Drop a request of the direction, if one is out.
    public var cancel: @MainActor @Sendable (_ chat: ChatID, _ direction: HistoryDirection) async -> Void
    public var events: @MainActor @Sendable (_ chat: ChatID) -> AsyncStream<ConversationEvent>

    public var send: @MainActor @Sendable (_ chat: ChatID, _ message: OutgoingText) async throws -> Void
    public var edit: @MainActor @Sendable (_ chat: ChatID, _ message: MessageItem, _ text: String) async throws -> Void
    public var retract: @MainActor @Sendable (_ chat: ChatID, _ message: MessageItem) async -> Void
    /// Add the reaction, or take it back when it is ours already.
    public var react: @MainActor @Sendable (_ chat: ChatID, _ message: MessageItem, _ emoji: String) async throws -> Void
    public var resend: @MainActor @Sendable (_ chat: ChatID, _ message: MessageItem) async -> Void
    public var forward: @MainActor @Sendable (_ chat: ChatID, _ message: MessageItem, _ to: ChatID) async -> Void
    public var sendFiles: @MainActor @Sendable (_ chat: ChatID, _ files: [OutgoingFile], _ caption: String) async throws -> Void
    public var sendVoice: @MainActor @Sendable (_ chat: ChatID, _ file: URL, _ duration: TimeInterval) async throws -> Void
    public var revisions: @MainActor @Sendable (_ chat: ChatID, _ message: MessageItem) async throws -> [Revision]
    /// Who has read it, in a room.
    public var readers: @MainActor @Sendable (_ chat: ChatID, _ message: MessageItem) async -> [String]

    public var markRead: @MainActor @Sendable (_ chat: ChatID, _ key: Int64) async -> Void
    /// `composing`, `paused`, `active`, `inactive`.
    public var chatState: @MainActor @Sendable (_ chat: ChatID, _ state: String) async -> Void
    /// The chat's draft and its stamp, as another device left it.
    public var draft: @MainActor @Sendable (_ chat: ChatID) async -> (text: String, date: Date?)
    public var saveDraft: @MainActor @Sendable (_ chat: ChatID, _ text: String) async -> Void
    public var setEncrypted: @MainActor @Sendable (_ chat: ChatID, _ on: Bool) async -> Void

    public var media: @MainActor @Sendable (_ chat: ChatID, _ message: MessageItem, _ index: Int) async -> MediaState
    /// The attachment's state as it moves (download progress, then the file).
    public var mediaChanges: @MainActor @Sendable (_ chat: ChatID, _ message: MessageItem, _ index: Int) -> AsyncStream<MediaState>
    public var fetchMedia: @MainActor @Sendable (_ chat: ChatID, _ message: MessageItem, _ index: Int) async -> Void

    public var acceptInvitation: @MainActor @Sendable (_ chat: ChatID, _ message: MessageItem) async throws -> Void
    public var declineInvitation: @MainActor @Sendable (_ chat: ChatID, _ message: MessageItem) async throws -> Void

    /// Messages of this chat matching the words, newest first.
    public var search: @MainActor @Sendable (_ chat: ChatID, _ query: String) async throws -> [MessageHit]
    /// Pins are the account's own, synced to its other devices; the chat is told nothing.
    public var setPinned: @MainActor @Sendable (_ chat: ChatID, _ key: Int64, _ pinned: Bool) async throws -> Void
    /// The stranger's banner: into the roster, or blocked.
    public var addContact: @MainActor @Sendable (_ chat: ChatID) async throws -> Void
    public var block: @MainActor @Sendable (_ chat: ChatID) async throws -> Void
    public var unblock: @MainActor @Sendable (_ chat: ChatID) async throws -> Void
    /// Back into a room, with a new nick or a password when the refusal asked for one.
    public var rejoin: @MainActor @Sendable (_ chat: ChatID, _ nick: String?, _ password: String?) async throws -> Void
    /// Into the room's call going on, or a new one.
    public var groupCall: @MainActor @Sendable (_ chat: ChatID, _ video: Bool) async throws -> Void
    /// A message OMEMO could not wrap, again in the clear.
    public var sendPlaintext: @MainActor @Sendable (_ chat: ChatID, _ message: MessageItem) async -> Void
    /// "Access from Files" in the settings: the composer offers the file picker.
    public var filesAllowed: @MainActor @Sendable () -> Bool
    /// "Keyboard When a Chat Opens" in the settings: the message field takes the focus.
    public var focusesOnOpen: @MainActor @Sendable () -> Bool
    /// Our vote in a poll, replacing the last; no choices takes it back. The row comes back edited.
    public var vote: @MainActor @Sendable (_ chat: ChatID, _ poll: String, _ choices: [Int]) async throws -> Void
    /// Close a poll of ours: it takes no more votes.
    public var closePoll: @MainActor @Sendable (_ chat: ChatID, _ poll: String) async throws -> Void
    /// Block them and report them to the server as spam (XEP-0377).
    public var reportSpam: @MainActor @Sendable (_ chat: ChatID) async throws -> Void
    /// A recorded round video message (a square mp4).
    public var sendVideoNote: @MainActor @Sendable (_ chat: ChatID, _ file: URL, _ duration: TimeInterval) async throws -> Void
    /// The messages waiting for their time, soonest first.
    public var scheduledMessages: @MainActor @Sendable (_ chat: ChatID) async throws -> [ScheduledMessage]
    /// Release one now, or cancel it; it leaves the list either way.
    public var sendScheduledNow: @MainActor @Sendable (_ chat: ChatID, _ key: Int64) async throws -> Void
    public var cancelScheduled: @MainActor @Sendable (_ chat: ChatID, _ key: Int64) async throws -> Void
    /// The account's sticker packs, and the server's public catalogue; the account's picks follow on every device.
    public var stickerPacks: @MainActor @Sendable (_ account: String) async -> [StickerPack]
    public var stickerCatalogue: @MainActor @Sendable (_ account: String) async throws -> [StickerPack]
    public var importStickers: @MainActor @Sendable (_ account: String, _ uri: String) async throws -> Void
    public var removeStickers: @MainActor @Sendable (_ account: String, _ pack: String) async throws -> Void
    public var sendSticker: @MainActor @Sendable (_ chat: ChatID, _ pack: String, _ sticker: String) async throws -> Void
    /// Press a bot's button under a message (XEP-0439); the bot answers or corrects the message.
    public var selectAction: @MainActor @Sendable (_ chat: ChatID, _ message: MessageItem, _ action: String) async throws -> Void
    /// The setting attaches previews of our links (`link_previews` always).
    public var attachesLinkPreviews: @MainActor @Sendable () -> Bool
    /// The preview a send of this link would attach; fetching it tells the site, as opening it would.
    public var previewLink: @MainActor @Sendable (_ chat: ChatID, _ url: URL) async throws -> LinkPreview
    /// Delete rows from this device only; the others in the chat keep them. A `deleted` event follows.
    public var deleteForMe: @MainActor @Sendable (_ chat: ChatID, _ messages: [MessageItem]) async throws -> Void
    /// Pin a message for everyone in the chat, or unpin it (whoever pinned it), by its row id.
    public var setSharedPin: @MainActor @Sendable (_ chat: ChatID, _ rowID: String, _ pinned: Bool) async throws -> Void

    public init(
        header: @escaping @MainActor @Sendable (ChatID) async -> ChatHeader,
        history: @escaping @MainActor @Sendable (ChatID, HistoryPage, HistoryDirection) async throws -> [MessageItem],
        jump: @escaping @MainActor @Sendable (ChatID, JumpTarget) async throws -> JumpResult,
        cancel: @escaping @MainActor @Sendable (ChatID, HistoryDirection) async -> Void,
        events: @escaping @MainActor @Sendable (ChatID) -> AsyncStream<ConversationEvent>,
        send: @escaping @MainActor @Sendable (ChatID, OutgoingText) async throws -> Void,
        edit: @escaping @MainActor @Sendable (ChatID, MessageItem, String) async throws -> Void,
        retract: @escaping @MainActor @Sendable (ChatID, MessageItem) async -> Void,
        react: @escaping @MainActor @Sendable (ChatID, MessageItem, String) async throws -> Void,
        resend: @escaping @MainActor @Sendable (ChatID, MessageItem) async -> Void,
        forward: @escaping @MainActor @Sendable (ChatID, MessageItem, ChatID) async -> Void,
        sendFiles: @escaping @MainActor @Sendable (ChatID, [OutgoingFile], String) async throws -> Void,
        sendVoice: @escaping @MainActor @Sendable (ChatID, URL, TimeInterval) async throws -> Void,
        revisions: @escaping @MainActor @Sendable (ChatID, MessageItem) async throws -> [Revision],
        readers: @escaping @MainActor @Sendable (ChatID, MessageItem) async -> [String],
        markRead: @escaping @MainActor @Sendable (ChatID, Int64) async -> Void,
        chatState: @escaping @MainActor @Sendable (ChatID, String) async -> Void,
        draft: @escaping @MainActor @Sendable (ChatID) async -> (text: String, date: Date?),
        saveDraft: @escaping @MainActor @Sendable (ChatID, String) async -> Void,
        setEncrypted: @escaping @MainActor @Sendable (ChatID, Bool) async -> Void,
        media: @escaping @MainActor @Sendable (ChatID, MessageItem, Int) async -> MediaState,
        mediaChanges: @escaping @MainActor @Sendable (ChatID, MessageItem, Int) -> AsyncStream<MediaState>,
        fetchMedia: @escaping @MainActor @Sendable (ChatID, MessageItem, Int) async -> Void,
        acceptInvitation: @escaping @MainActor @Sendable (ChatID, MessageItem) async throws -> Void,
        declineInvitation: @escaping @MainActor @Sendable (ChatID, MessageItem) async throws -> Void,
        search: @escaping @MainActor @Sendable (ChatID, String) async throws -> [MessageHit],
        setPinned: @escaping @MainActor @Sendable (ChatID, Int64, Bool) async throws -> Void,
        addContact: @escaping @MainActor @Sendable (ChatID) async throws -> Void,
        block: @escaping @MainActor @Sendable (ChatID) async throws -> Void,
        unblock: @escaping @MainActor @Sendable (ChatID) async throws -> Void = { _ in },
        rejoin: @escaping @MainActor @Sendable (ChatID, String?, String?) async throws -> Void = { _, _, _ in },
        groupCall: @escaping @MainActor @Sendable (ChatID, Bool) async throws -> Void = { _, _ in },
        sendPlaintext: @escaping @MainActor @Sendable (ChatID, MessageItem) async -> Void = { _, _ in },
        filesAllowed: @escaping @MainActor @Sendable () -> Bool = { true },
        focusesOnOpen: @escaping @MainActor @Sendable () -> Bool = { false },
        vote: @escaping @MainActor @Sendable (ChatID, String, [Int]) async throws -> Void = { _, _, _ in },
        closePoll: @escaping @MainActor @Sendable (ChatID, String) async throws -> Void = { _, _ in },
        reportSpam: @escaping @MainActor @Sendable (ChatID) async throws -> Void = { _ in },
        sendVideoNote: @escaping @MainActor @Sendable (ChatID, URL, TimeInterval) async throws -> Void = { _, _, _ in },
        stickerPacks: @escaping @MainActor @Sendable (String) async -> [StickerPack] = { _ in [] },
        stickerCatalogue: @escaping @MainActor @Sendable (String) async throws -> [StickerPack] = { _ in [] },
        importStickers: @escaping @MainActor @Sendable (String, String) async throws -> Void = { _, _ in },
        removeStickers: @escaping @MainActor @Sendable (String, String) async throws -> Void = { _, _ in },
        sendSticker: @escaping @MainActor @Sendable (ChatID, String, String) async throws -> Void = { _, _, _ in },
        scheduledMessages: @escaping @MainActor @Sendable (ChatID) async throws -> [ScheduledMessage] = { _ in [] },
        sendScheduledNow: @escaping @MainActor @Sendable (ChatID, Int64) async throws -> Void = { _, _ in },
        cancelScheduled: @escaping @MainActor @Sendable (ChatID, Int64) async throws -> Void = { _, _ in },
        selectAction: @escaping @MainActor @Sendable (ChatID, MessageItem, String) async throws -> Void = { _, _, _ in },
        attachesLinkPreviews: @escaping @MainActor @Sendable () -> Bool = { false },
        previewLink: @escaping @MainActor @Sendable (ChatID, URL) async throws -> LinkPreview = { _, url in LinkPreview(url: url) },
        deleteForMe: @escaping @MainActor @Sendable (ChatID, [MessageItem]) async throws -> Void = { _, _ in },
        setSharedPin: @escaping @MainActor @Sendable (ChatID, String, Bool) async throws -> Void = { _, _, _ in }
    ) {
        self.header = header
        self.history = history
        self.jump = jump
        self.cancel = cancel
        self.events = events
        self.send = send
        self.edit = edit
        self.retract = retract
        self.react = react
        self.resend = resend
        self.forward = forward
        self.sendFiles = sendFiles
        self.sendVoice = sendVoice
        self.revisions = revisions
        self.readers = readers
        self.markRead = markRead
        self.chatState = chatState
        self.draft = draft
        self.saveDraft = saveDraft
        self.setEncrypted = setEncrypted
        self.media = media
        self.mediaChanges = mediaChanges
        self.fetchMedia = fetchMedia
        self.acceptInvitation = acceptInvitation
        self.declineInvitation = declineInvitation
        self.search = search
        self.setPinned = setPinned
        self.addContact = addContact
        self.block = block
        self.unblock = unblock
        self.rejoin = rejoin
        self.groupCall = groupCall
        self.sendPlaintext = sendPlaintext
        self.filesAllowed = filesAllowed
        self.focusesOnOpen = focusesOnOpen
        self.vote = vote
        self.closePoll = closePoll
        self.reportSpam = reportSpam
        self.attachesLinkPreviews = attachesLinkPreviews
        self.selectAction = selectAction
        self.scheduledMessages = scheduledMessages
        self.stickerPacks = stickerPacks
        self.sendVideoNote = sendVideoNote
        self.stickerCatalogue = stickerCatalogue
        self.importStickers = importStickers
        self.removeStickers = removeStickers
        self.sendSticker = sendSticker
        self.sendScheduledNow = sendScheduledNow
        self.cancelScheduled = cancelScheduled
        self.previewLink = previewLink
        self.deleteForMe = deleteForMe
        self.setSharedPin = setSharedPin
    }
}
