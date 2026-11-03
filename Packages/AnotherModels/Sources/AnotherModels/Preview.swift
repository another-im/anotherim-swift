import Foundation

/// A message in a line: the chat list, a quote, a pinned message, a search
/// hit. One mapping from a row to its symbol and words, for every screen.
public struct MessagePreview: Hashable, Sendable {
    public var symbol: String?
    public var text: String
    /// "You" for our own, the nick in a room, nil in a 1:1 or for a call.
    public var author: String?

    public init(symbol: String? = nil, text: String, author: String? = nil) {
        (self.symbol, self.text, self.author) = (symbol, text, author)
    }

    /// `inRoom`: name the author of others' messages too.
    public init(_ message: MessageItem, inRoom: Bool = false) {
        let (symbol, text) = Self.parts(message)
        var author: String?
        if case .call = message.kind {
            author = nil
        } else if message.sender.isMe {
            author = localized("You")
        } else if inRoom {
            author = message.sender.name
        }
        let forwarded = message.forward == nil ? text : localized("Forwarded: %@", text)
        self.init(symbol: symbol, text: forwarded, author: author)
    }

    /// A quote as the backend words it: the quoted row's `reply_kind`
    /// (`image`, `video`, `video_note`, `audio`, `voice`, `file`, `sticker`,
    /// `album`; "" for text) and its words (the caption; a file's or a
    /// sound's name when it has none). Said as the row itself would be.
    public init(replyKind: String, text: String) {
        switch replyKind {
        case "":
            self.init(text: text)

        case "album":
            self.init(symbol: "photo.on.rectangle", text: text.isEmpty ? localized("Album") : text)

        default:
            let named = replyKind == "file" || replyKind == "audio"
            let kind = Attachment.Kind(kind: replyKind, type: replyKind, mime: "", name: named ? text : "")
            let (symbol, words) = Self.media([Attachment(kind: kind, name: named ? text : "")], caption: named ? "" : text)
            self.init(symbol: symbol, text: words)
        }
    }

    private static func parts(_ message: MessageItem) -> (String?, String) {
        let caption = message.body.trimmingCharacters(in: .whitespacesAndNewlines)
        switch message.kind {
        case .text: return (nil, caption)
        case .media: return media(message.attachments, caption: caption)
        case .sticker(let emoji): return ("face.smiling", emoji ?? localized("Sticker"))
        case .call(let log): return (log.symbol, [log.title, log.durationText].compactMap(\.self).joined(separator: " · "))
        case .location(let place): return ("location", place.title.isEmpty ? localized("Location") : place.title)
        case .contact(let card): return ("person.crop.circle", card.title.isEmpty ? localized("Contact") : card.title)
        case .poll(let poll): return ("chart.bar", poll.question.isEmpty ? localized("Poll") : poll.question)
        case .invitation(let room, let video):
            if let video { return (video ? "video" : "phone", localized(video ? "Video group call" : "Group call")) }
            return ("person.3", localized("Invitation to %@", room))
        case .notice: return (nil, caption)
        case .unreadable(let count): return ("lock", localized("%lld messages not decrypted", count))
        case .retracted: return ("trash", localized("Message deleted"))
        }
    }

    private static func media(_ attachments: [Attachment], caption: String) -> (String?, String) {
        guard let first = attachments.first else { return (nil, caption) }
        let symbol: String
        let word: String
        if attachments.count > 1 {
            let pictures = attachments.allSatisfy { $0.kind == .image || $0.kind == .video }
            (symbol, word) = pictures ? ("photo.on.rectangle", localized("Album")) : ("paperclip", localized("%lld attachments", attachments.count))
        } else {
            switch first.kind {
            case .image: (symbol, word) = ("photo", localized("Photo"))
            case .video: (symbol, word) = ("video", localized("Video"))
            case .gif: (symbol, word) = ("photo", "GIF")
            case .voice: (symbol, word) = ("mic", localized("Voice message"))
            case .videoNote: (symbol, word) = ("video.circle", localized("Video message"))
            case .audio: (symbol, word) = ("music.note", first.name.isEmpty ? localized("Audio") : first.name)
            case .sticker: (symbol, word) = ("face.smiling", localized("Sticker"))
            case .file: (symbol, word) = ("doc", first.name.isEmpty ? localized("File") : first.name)
            }
        }
        return (symbol, caption.isEmpty ? word : caption)
    }
}
