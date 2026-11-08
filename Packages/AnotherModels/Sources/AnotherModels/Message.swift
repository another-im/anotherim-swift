import Foundation

/// A transcript row.
public struct MessageItem: Identifiable, Hashable, Sendable {
    /// Stable for the row's life: our own id for what we sent (its timestamp
    /// changes when the server confirms it), else the timestamp.
    public var id: String
    /// The row's key for every call about it (edit, react, retract, read):
    /// the wire's microsecond `timestamp`, the current one.
    public var key: Int64
    public var date: Date
    public var sender: Sender
    public var kind: Kind
    /// Text, or a media's caption.
    public var body: String
    public var attachments: [Attachment]
    public var reply: Reply?
    public var forward: Forward?
    public var reactions: [Reaction]
    /// Outgoing rows only.
    public var delivery: Delivery?
    public var failReason: String?
    public var edited: Bool
    public var encryption: Encryption
    /// The body's XEP-0393 styling; nil draws it plain.
    public var styled: [StyledBlock]?
    public var mentions: [Mention] = []
    /// It names us (libtacky's rules: noping, roles, our nick).
    public var mentionsMe = false
    /// OMEMO from a device not trusted (yet).
    public var untrustedSender = false
    /// Ours in an OMEMO room: the members none of whose devices it could be encrypted to.
    public var leftOut: [String] = []
    /// A bot's buttons under it (XEP-0439 actions): an id to press, a label.
    public var actions: [QuickAction] = []
    /// A bot's suggested replies (XEP-0439 responses): a label, the words sent.
    public var responses: [QuickResponse] = []
    public var links: [LinkPreview] = []
    /// Earlier forms are kept (`revisions` lists them).
    public var hasHistory = false
    /// A failed send OMEMO could not encrypt: it may go out in the clear.
    public var encryptFailed = false
    /// The backend's own id for the row (`Message.id`), what `delete` and
    /// the shared pins name; empty for a row that is not stored.
    public var rowID = ""

    public init(
        key: Int64, ownID: String = "", sender: Sender, kind: Kind = .text, body: String = "",
        attachments: [Attachment] = [], reply: Reply? = nil, forward: Forward? = nil, reactions: [Reaction] = [],
        delivery: Delivery? = nil, failReason: String? = nil, edited: Bool = false, encryption: Encryption = .none
    ) {
        self.id = ownID.isEmpty ? "ts:\(key)" : "own:\(ownID)"
        self.key = key
        self.date = Date(microseconds: key)
        self.sender = sender
        self.kind = kind
        self.body = body
        self.attachments = attachments
        self.reply = reply
        self.forward = forward
        self.reactions = reactions
        self.delivery = delivery
        self.failReason = failReason
        self.edited = edited
        self.encryption = encryption
    }

    public enum Kind: Hashable, Sendable {
        case text
        /// Pictures, video, voice, files: see `attachments`.
        case media
        case sticker(emoji: String?)
        case call(CallLog)
        case location(Place)
        case contact(ContactCard)
        case poll(Poll)
        /// An invitation to a room, or to a group call.
        case invitation(room: String, video: Bool?)
        /// "Alice joined", key changes: centred, not a bubble.
        case notice
        /// Messages this device could not read, folded into one row.
        case unreadable(count: Int)
        /// Deleted by its sender or a moderator.
        case retracted
    }

    public enum Encryption: String, Hashable, Sendable {
        case none, omemo, unreadable
    }
}

/// A button a bot put under its message (XEP-0439).
public struct QuickAction: Hashable, Sendable {
    public var id: String
    public var label: String

    public init(id: String, label: String) { (self.id, self.label) = (id, label) }
}

/// A reply a bot suggests (XEP-0439): `value` is what goes, `label` what shows.
public struct QuickResponse: Hashable, Sendable {
    public var label: String
    public var value: String

    public init(label: String, value: String) { (self.label, self.value) = (label, value) }
}

/// A shared place (XEP-0080): where, how near, and the name and address
/// its sender gave (a venue), "" for none.
public struct Place: Hashable, Sendable {
    public var latitude: Double
    public var longitude: Double
    /// Metres; nil when not known.
    public var accuracy: Double?
    public var name: String
    public var address: String

    public init(latitude: Double, longitude: Double, accuracy: Double? = nil, name: String = "", address: String = "") {
        (self.latitude, self.longitude, self.accuracy, self.name, self.address) = (latitude, longitude, accuracy, name, address)
    }

    /// The name, else the address; "" when the sender gave neither.
    public var title: String { name.isEmpty ? address : name }
}

/// A poll (urn:fluux:poll:0): a vote is a reaction everyone in the chat
/// sees, the counts the backend's tally of them or the creator's. A
/// `closes` row is the creator's final tally, nothing to vote in.
public struct Poll: Hashable, Sendable {
    public struct Option: Hashable, Sendable {
        /// What a vote for it reacts with.
        public var emoji: String
        public var label: String
        public var count: Int

        public init(emoji: String, label: String, count: Int = 0) {
            (self.emoji, self.label, self.count) = (emoji, label, count)
        }
    }

    /// What a vote names it by; "" in a room until the room reflects it.
    public var id: String
    public var question: String
    public var description: String
    public var options: [Option]
    public var allowMultiple: Bool
    /// The counts stay hidden until we vote (the creator asked so).
    public var hideResults: Bool
    public var deadline: Date?
    public var closed: Bool
    /// The row closing a poll, with its final tally.
    public var closes: Bool
    /// A closing row not yet checked against its poll.
    public var unverified: Bool
    /// Our choices, by option index; empty before we vote.
    public var mine: [Int]
    public var total: Int

    public init(
        id: String, question: String, description: String = "", options: [Option], allowMultiple: Bool = false, hideResults: Bool = false,
        deadline: Date? = nil, closed: Bool = false, closes: Bool = false, unverified: Bool = false, mine: [Int] = [], total: Int = 0
    ) {
        (self.id, self.question, self.description, self.options, self.allowMultiple, self.hideResults) = (id, question, description, options, allowMultiple, hideResults)
        (self.deadline, self.closed, self.closes, self.unverified, self.mine, self.total) = (deadline, closed, closes, unverified, mine, total)
    }

    /// Takes no more votes: closed, a closing row, or past its deadline.
    public func isOver(at now: Date) -> Bool { closed || closes || deadline.map { $0 <= now } == true }

    /// The counts show: once we voted or it is over, unless hidden until then.
    public func showsResults(at now: Date) -> Bool { !mine.isEmpty || isOver(at: now) }
}

/// A shared contact (urn:tacky:contact:0): the JID ("" when the card names
/// only phones), the name its sender gave it, and the phones.
public struct ContactCard: Hashable, Sendable {
    public var jid: String
    public var name: String
    public var phones: [String]

    public init(jid: String, name: String = "", phones: [String] = []) {
        (self.jid, self.name, self.phones) = (jid, name, phones)
    }

    /// The name, else the JID, else the first phone.
    public var title: String { [name, jid, phones.first ?? ""].first { !$0.isEmpty } ?? "" }
}

public struct Sender: Hashable, Sendable {
    /// Bare JID in a 1:1, the real JID in a room when it is known.
    public var jid: String
    /// The name it goes by here (nick in a room).
    public var name: String
    public var isMe: Bool

    public init(jid: String, name: String, isMe: Bool = false) {
        (self.jid, self.name, self.isMe) = (jid, name, isMe)
    }
}

public struct Attachment: Hashable, Sendable {
    public enum Kind: String, Hashable, Sendable {
        case image, video, gif, voice, videoNote, audio, sticker, file
    }

    public var kind: Kind
    public var name: String
    public var mime: String
    public var size: Int64?
    /// Width over height, when the sender said, so the box is right before the bytes.
    public var aspect: Double?
    public var duration: Double?
    /// The sender's tiny preview (a data URI's bytes).
    public var thumbnail: Data?
    public var url: URL?

    public init(
        kind: Kind, name: String = "", mime: String = "", size: Int64? = nil, aspect: Double? = nil,
        duration: Double? = nil, thumbnail: Data? = nil, url: URL? = nil
    ) {
        (self.kind, self.name, self.mime, self.size, self.aspect, self.duration, self.thumbnail, self.url) =
            (kind, name, mime, size, aspect, duration, thumbnail, url)
    }
}

public extension Attachment.Kind {
    /// A file's `kind` (`voice`, `video_note`, `sticker` or ""), `type` and
    /// media type; with neither saying more than "a file", its `name`'s
    /// extension (an encrypted share comes with no media type, and the
    /// backend types only pictures by name).
    init(kind: String, type: String, mime: String, name: String = "") {
        let mime = mime.lowercased()
        switch kind {
        case "voice": self = .voice
        case "video_note": self = .videoNote
        case "sticker": self = .sticker

        default:
            if mime == "image/gif" {
                self = .gif
            } else if type == "image" || mime.hasPrefix("image/") {
                self = .image
            } else if type == "video" || mime.hasPrefix("video/") {
                self = .video
            } else if type == "audio" || mime.hasPrefix("audio/") {
                self = .audio
            } else if mime.isEmpty || mime == "application/octet-stream" {
                self = Self.byExtension[(name as NSString).pathExtension.lowercased()] ?? .file
            } else {
                self = .file
            }
        }
    }

    private static let byExtension: [String: Self] = [
        "png": .image, "jpg": .image, "jpeg": .image, "heic": .image, "heif": .image, "webp": .image, "bmp": .image, "tif": .image, "tiff": .image,
        "gif": .gif,
        "mov": .video, "mp4": .video, "m4v": .video, "webm": .video, "mkv": .video, "avi": .video, "3gp": .video,
        "mp3": .audio, "m4a": .audio, "aac": .audio, "wav": .audio, "ogg": .audio, "oga": .audio, "opus": .audio, "flac": .audio
    ]
}

public struct Reply: Hashable, Sendable {
    /// The quoted row's key, to jump to it; nil when it is not known here.
    public var key: Int64?
    public var author: String
    public var authorJID: String
    public var preview: MessagePreview

    public init(key: Int64?, author: String, authorJID: String, preview: MessagePreview) {
        (self.key, self.author, self.authorJID, self.preview) = (key, author, authorJID, preview)
    }
}

public struct Forward: Hashable, Sendable {
    public var author: String
    public var date: Date?

    public init(author: String, date: Date? = nil) {
        (self.author, self.date) = (author, date)
    }
}

public struct Reaction: Hashable, Sendable {
    public var emoji: String
    public var reactors: [String]
    public var mine: Bool

    public init(emoji: String, reactors: [String], mine: Bool) {
        (self.emoji, self.reactors, self.mine) = (emoji, reactors, mine)
    }
}

public extension Date {
    /// The wire's microsecond stamps.
    init(microseconds: Int64) {
        self.init(timeIntervalSince1970: Double(microseconds) / 1_000_000)
    }
}
