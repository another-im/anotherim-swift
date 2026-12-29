import Foundation

/// The one-line preview of a chat's last message, the Qt/JS `messagePreview`
/// rule: "You: …" for our own, "Message deleted", "Photo", the file name,
/// "Voice message", a sticker's emoji or "Sticker", "App: name", the call
/// phrases, "Forwarded: …". The row itself draws `parts`: a file's glyph
/// and word in place of its picture.
enum ChatMessagePreview {
    /// The media kind whose glyph leads a row's words (anotherim-js
    /// `PreviewKind`): one file, never a sticker, a tombstone or several.
    enum Kind: Equatable {
        case image, video, voice, file

        /// Web's `KIND_ICON` (image, videoCam, mic, insertDriveFile) in SF Symbols.
        var symbol: String {
            switch self {
            case .image: "photo"
            case .video: "video"
            case .voice: "mic"
            case .file: "doc"
            }
        }
    }

    /// The newest message in the row's parts (anotherim-js `previewParts`):
    /// who said it, whether it is a forward, the media kind whose glyph
    /// stands for it, and the words after them -- the caption under a
    /// glyph, else "Picture", "Video", a note's kind, a file's name; never
    /// a thumbnail, so every row keeps one height.
    struct Parts: Equatable {
        /// "You" or a room-mate's nick, said before a colon; "" for the 1:1 peer or a call.
        var lead = ""
        /// A forward is web's arrow ahead of the words rather than "Forwarded:".
        var forwarded = false
        var kind: Kind?
        var words = ""
    }

    static func text(for entry: ChatEntry, limit: Int = 60) -> String {
        guard let message = entry.lastMessage else { return "" }
        return text(for: message, groupchat: entry.groupchat, limit: limit)
    }

    static func text(for message: TackyMessage, groupchat: Bool = false, limit: Int = 60) -> String {
        var text = collapsed(line(of: message))
        if !text.isEmpty, message.call == nil, !message.retracted, message.isForward {
            text = String(localized: "ChatsList.preview.forwarded", defaultValue: "Forwarded: \(text)")
        }
        let who = author(of: message, groupchat: groupchat)
        text = cut(text, limit)
        return !who.isEmpty && !text.isEmpty ? "\(who): \(text)" : text
    }

    static func parts(for entry: ChatEntry, limit: Int = 60) -> Parts {
        guard let message = entry.lastMessage else { return Parts() }
        return parts(for: message, groupchat: entry.groupchat, limit: limit)
    }

    static func parts(for message: TackyMessage, groupchat: Bool = false, limit: Int = 60) -> Parts {
        var parts = Parts(
            lead: author(of: message, groupchat: groupchat),
            forwarded: message.call == nil && !message.retracted && message.isForward
        )
        if let kind = kind(of: message) {
            parts.kind = kind
            let caption = collapsed(shownBody(message))
            parts.words = cut(caption.isEmpty ? mediaWord(message.attachments.first, kind: kind) : caption, limit)
        } else {
            parts.words = cut(collapsed(line(of: message)), limit)
        }
        return parts
    }

    /// A spoiler in a preview, a quote or a notice: its hint, never its words or files.
    static func spoilerWord(_ hint: String) -> String {
        let hint = hint.trimmingCharacters(in: .whitespacesAndNewlines)
        return hint.isEmpty
            ? String(localized: "Chat.spoiler", defaultValue: "Spoiler")
            : String(localized: "Chat.spoiler.hint", defaultValue: "Spoiler: \(hint)")
    }

    /// The glyph's kind for a message of one file (anotherim-js `previewKind`);
    /// nil for words, a sticker (its emoji or word says it), a tombstone or several files.
    static func kind(of message: TackyMessage) -> Kind? {
        guard !message.retracted, !message.spoiler, !message.isSticker, message.content?.type == .media,
              message.attachments.count == 1, let file = message.attachments.first
        else { return nil }
        if file.kind == "voice" { return .voice }
        if file.isVideoNote || file.type == "video" || file.mime.lowercased().hasPrefix("video/") { return .video }
        if file.type == "image" { return .image }
        return .file
    }

    /// What a caption-less file is called after its glyph (anotherim-js
    /// `mediaWord`): "Picture", "Video", a note's kind, a file's name.
    static func mediaWord(_ file: TackyAttachment?, kind: Kind) -> String {
        switch kind {
        case .image:
            return String(localized: "ChatsList.preview.picture", defaultValue: "Picture")

        case .voice:
            return String(localized: "ChatsList.preview.voice", defaultValue: "Voice message")

        case .video:
            if file?.isVideoNote == true {
                return String(localized: "ChatsList.preview.videoNote", defaultValue: "Video message")
            }
            if file?.kind == "animation" {
                return String(localized: "ChatsList.preview.gif", defaultValue: "GIF")
            }
            return String(localized: "Chat.message.reply.video", defaultValue: "Video")

        case .file:
            let name = file?.name ?? ""
            return name.isEmpty ? String(localized: .chatAttachmentsFile) : name
        }
    }

    /// A file with no caption as its notice says it (anotherim-js `noticeWords`): the row's words, a voice message's
    /// or a video's with its length; nil for any other message.
    static func fileNotice(for message: TackyMessage) -> String? {
        guard message.content?.type == .media, !message.attachments.isEmpty, collapsed(shownBody(message)).isEmpty else { return nil }
        let parts = parts(for: message, limit: .max)
        let words = parts.words.withoutInvisibleControls
        guard parts.kind == .voice || parts.kind == .video, let file = message.attachments.first, file.kind != "animation" else {
            return words.isEmpty ? nil : words
        }
        return withLength(words, milliseconds: file.durationMilliseconds)
    }

    /// The same by `notify <Notify>`'s `file_kind` alone, where the row did not come first; nil for a kind not known.
    static func fileNotice(kind: String, milliseconds: Int) -> String? {
        guard let word = ChatReplyPreview.kindPreview(kind == "picture" ? "image" : kind)?.label else { return nil }
        return kind == "voice" || kind == "video" ? withLength(word, milliseconds: Int64(milliseconds)) : word
    }

    /// "Voice message, 0:12"
    private static func withLength(_ word: String, milliseconds: Int64) -> String {
        guard milliseconds > 0 else { return word }
        let length = AttachmentFormatting.duration(milliseconds: max(1000, milliseconds))
        return String(localized: "Notice.fileLength", defaultValue: "\(word), \(length)")
    }

    /// What a sticker is called where its picture is not drawn (anotherim-js
    /// `stickerWord`): its name when that is one emoji, else "Sticker".
    static func stickerWord(_ message: TackyMessage) -> String {
        let name = message.body.trimmingCharacters(in: .whitespacesAndNewlines)
        return isOneEmoji(name) ? name : String(localized: "Stickers.sticker", defaultValue: "Sticker")
    }

    /// One emoji, a skin tone, a keycap or a ZWJ sequence included; not a
    /// digit or a letter that only has an emoji form.
    static func isOneEmoji(_ text: String) -> Bool {
        guard text.count == 1, let first = text.unicodeScalars.first, first.properties.isEmoji else { return false }
        return first.properties.isEmojiPresentation || text.unicodeScalars.count > 1
    }

    /// The line of a message with neither its author nor a forward's mark.
    private static func line(of message: TackyMessage) -> String {
        if message.retracted {
            return message.retractedWords
        }
        if let call = message.call {
            return callPreview(call)
        }
        if message.spoiler {
            return spoilerWord(message.spoilerHint)
        }
        if message.isSticker {
            return stickerWord(message)
        }
        if let card = ChatCardPreview.text(for: message) {
            return card
        }
        // The message's own words: a quote at its start goes (a reply's,
        // or a client's "Quote"), and the ``` lines that frame a block in
        // the bubble say nothing on one line (anotherim-js `messagePreview`).
        let body = MessageStyling.withoutFences(MessageStyling.withoutQuote(shownBody(message)))
        if body.isEmpty, message.content?.type == .media {
            return attachmentPreview(message.attachments)
        }
        return body
    }

    /// The body, but a caption that is one `aesgcm://` link (anotherim-js
    /// `messageBody`): a share's stand-in, its key in the fragment, never words.
    /// A spoiler's words (`spans`) are not in it.
    private static func shownBody(_ message: TackyMessage) -> String {
        let body = BodyLinks.veiled(message.body, spans: message.spans)
        guard message.content?.type == .media else { return body }
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let isShare = (trimmed.hasPrefix("aesgcm://") || trimmed.hasPrefix("aescbc://"))
            && !trimmed.contains(where: \.isWhitespace)
        return isShare ? "" : body
    }

    /// "You" for our own, a room-mate's nick in a room, "" for the peer or a call.
    private static func author(of message: TackyMessage, groupchat: Bool) -> String {
        guard message.call == nil else { return "" }
        if message.isOutgoing {
            return String(localized: .chatMessageYou)
        }
        guard groupchat else { return "" }
        return message.nick.isEmpty
            ? String(message.fromJID.split(separator: "/", maxSplits: 1).dropFirst().first ?? "")
            : message.nick
    }

    private static func collapsed(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func cut(_ text: String, _ limit: Int) -> String {
        text.count > limit ? String(text.prefix(limit - 1)) + "…" : text
    }

    /// A caption-less attachment list: "Photo", the file's name, or a count.
    static func attachmentPreview(_ attachments: [TackyAttachment]) -> String {
        guard let first = attachments.first else { return "" }
        if attachments.count > 1 {
            return String(localized: "ChatsList.preview.attachments", defaultValue: "\(attachments.count) attachments")
        }
        if first.kind == "voice" {
            return String(localized: "ChatsList.preview.voice", defaultValue: "Voice message")
        }
        if first.kind == "video_note" {
            return String(localized: "ChatsList.preview.videoNote", defaultValue: "Video message")
        }
        if first.type == "image" {
            return String(localized: "ChatsList.preview.photo", defaultValue: "Photo")
        }
        return first.name.isEmpty ? String(localized: .chatAttachmentsFile) : first.name
    }

    /// How a logged call went, in the words the call log row uses, short.
    static func callPreview(_ call: TackyCallLog) -> String {
        let glyph = call.video ? "\u{1F4F9}" : "\u{260E}"
        return "\(glyph) \(callPhrase(call))"
    }

    static func callPhrase(_ call: TackyCallLog) -> String {
        switch call.state {
        case .missed:
            return String(localized: "Calls.log.missed", defaultValue: "Missed call")

        case .unanswered:
            return String(localized: "Calls.log.noAnswer", defaultValue: "No answer")

        case .declined:
            return call.outgoing
                ? String(localized: "Calls.log.declinedByContact", defaultValue: "Call declined by contact")
                : String(localized: "Calls.log.declined", defaultValue: "Call declined")

        case .failed:
            return String(localized: "Calls.log.failed", defaultValue: "Call failed")

        case .otherDevice:
            return String(localized: "Calls.log.otherDevice", defaultValue: "Answered on another device")

        case .ended:
            return call.outgoing
                ? String(localized: "Calls.log.outgoing", defaultValue: "Outgoing call")
                : String(localized: "Calls.log.incoming", defaultValue: "Incoming call")
        }
    }
}
