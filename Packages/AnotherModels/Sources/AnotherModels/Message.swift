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
    public var links: [LinkPreview] = []
    /// Earlier forms are kept (`revisions` lists them).
    public var hasHistory = false
    /// A failed send OMEMO could not encrypt: it may go out in the clear.
    public var encryptFailed = false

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
        case location(String)
        case contact(String)
        case poll(String)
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
