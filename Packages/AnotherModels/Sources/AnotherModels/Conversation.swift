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

/// A message pinned to the top of a chat.
public struct PinnedMessage: Hashable, Sendable {
    public var key: Int64
    public var preview: MessagePreview

    public init(key: Int64, preview: MessagePreview) {
        (self.key, self.preview) = (key, preview)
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

    public init(server: String? = nil, remote: String? = nil, failReason: String? = nil) {
        (self.server, self.remote, self.failReason) = (server, remote, failReason)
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

    public init(text: String, reply: Int64? = nil, mentions: [Mention] = []) {
        (self.text, self.reply, self.mentions) = (text, reply, mentions)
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
    public var setPinned: @MainActor @Sendable (_ chat: ChatID, _ message: MessageItem, _ pinned: Bool) async throws -> Void
    /// The stranger's banner: into the roster, or blocked.
    public var addContact: @MainActor @Sendable (_ chat: ChatID) async throws -> Void
    public var block: @MainActor @Sendable (_ chat: ChatID) async throws -> Void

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
        setPinned: @escaping @MainActor @Sendable (ChatID, MessageItem, Bool) async throws -> Void,
        addContact: @escaping @MainActor @Sendable (ChatID) async throws -> Void,
        block: @escaping @MainActor @Sendable (ChatID) async throws -> Void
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
    }
}
