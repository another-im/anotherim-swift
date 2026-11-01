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
            author = "You"
        } else if inRoom {
            author = message.sender.name
        }
        let forwarded = message.forward == nil ? text : "Forwarded: \(text)"
        self.init(symbol: symbol, text: forwarded, author: author)
    }

    private static func parts(_ message: MessageItem) -> (String?, String) {
        let caption = message.body.trimmingCharacters(in: .whitespacesAndNewlines)
        switch message.kind {
        case .text: return (nil, caption)
        case .media: return media(message.attachments, caption: caption)
        case .sticker(let emoji): return ("face.smiling", emoji ?? "Sticker")
        case .call(let log): return (log.symbol, [log.title, log.durationText].compactMap(\.self).joined(separator: " · "))
        case .location(let place): return ("location", place.isEmpty ? "Location" : place)
        case .contact(let name): return ("person.crop.circle", name.isEmpty ? "Contact" : name)
        case .poll(let question): return ("chart.bar", question.isEmpty ? "Poll" : question)
        case .invitation(let room, let video):
            if let video { return (video ? "video" : "phone", video ? "Video group call" : "Group call") }
            return ("person.3", "Invitation to \(room)")
        case .notice: return (nil, caption)
        case .unreadable(let count): return ("lock", count == 1 ? "Message not decrypted" : "\(count) messages not decrypted")
        case .retracted: return ("trash", "Message deleted")
        }
    }

    private static func media(_ attachments: [Attachment], caption: String) -> (String?, String) {
        guard let first = attachments.first else { return (nil, caption) }
        let symbol: String
        let word: String
        if attachments.count > 1 {
            let pictures = attachments.allSatisfy { $0.kind == .image || $0.kind == .video }
            (symbol, word) = pictures ? ("photo.on.rectangle", "Album") : ("paperclip", "\(attachments.count) attachments")
        } else {
            switch first.kind {
            case .image: (symbol, word) = ("photo", "Photo")
            case .video: (symbol, word) = ("video", "Video")
            case .gif: (symbol, word) = ("photo", "GIF")
            case .voice: (symbol, word) = ("mic", "Voice message")
            case .videoNote: (symbol, word) = ("video.circle", "Video message")
            case .audio: (symbol, word) = ("music.note", first.name.isEmpty ? "Audio" : first.name)
            case .sticker: (symbol, word) = ("face.smiling", "Sticker")
            case .file: (symbol, word) = ("doc", first.name.isEmpty ? "File" : first.name)
            }
        }
        return (symbol, caption.isEmpty ? word : caption)
    }
}
