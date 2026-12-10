import SwiftUI
import UIKit

/// The quote of a message (XEP-0461): a bar in the author's colour at the leading edge over a wash of it, the
/// author's name in that colour, a line or two of the words, and the quoted file's thumbnail or its kind's
/// glyph. One look in a bubble and in the composer's banner.
struct ChatQuote: View {
    let author: String
    let text: String?
    var isRetracted = false
    var attachments: [TackyAttachment] = []
    /// libtacky's `reply_kind`, for a quoted file the row does not carry
    var kind = ""
    let tint: Color
    var textColor: Color = SharedStyle.Colors.Text.main
    var lineLimit = 2

    static let barWidth: CGFloat = 3

    var body: some View {
        HStack(spacing: SharedStyle.Space.x8) {
            if let attachment = shownAttachment {
                tile {
                    if let image = AttachmentThumbCache.thumb(attachment) {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                    } else {
                        glyph(Self.mediaKind(attachment).symbol)
                    }
                }
            } else if let preview = isRetracted ? nil : Self.kindPreview(kind) {
                tile { glyph(preview.icon) }
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(author)
                    .font(SharedStyle.Fonts.subheadline.weight(.semibold))
                    .foregroundStyle(tint)
                    .lineLimit(1)
                Text(previewText)
                    .font(SharedStyle.Fonts.subheadline)
                    .foregroundStyle(isRetracted ? SharedStyle.Colors.Chat.systemText : textColor)
                    .lineLimit(lineLimit)
                    .multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.leading, Self.barWidth + SharedStyle.Space.x6)
        .padding(.trailing, SharedStyle.Space.x8)
        .padding(.vertical, SharedStyle.Space.x4)
        .background(tint.opacity(0.14))
        .overlay(alignment: .leading) {
            tint.frame(width: Self.barWidth)
        }
        .clipShape(RoundedRectangle(cornerRadius: SharedStyle.Radius.small, style: .continuous))
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(localized: "Chat.message.reply.accessibility", defaultValue: "Reply to \(author): \(previewText)"))
    }

    private var shownAttachment: TackyAttachment? {
        isRetracted ? nil : attachments.first
    }

    var previewText: String {
        if isRetracted { return String(localized: .chatMessageDeleted) }
        if kind == "sticker" || shownAttachment?.isSticker == true {
            return Self.stickerQuote(text ?? "")
        }
        let trimmed = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        // an action is quoted as it is drawn
        if trimmed.hasPrefix("/me ") { return "* \(author) \(trimmed.dropFirst(4))" }
        if !trimmed.isEmpty { return trimmed }
        if let attachment = shownAttachment {
            return attachments.count > 1
                ? ChatMessagePreview.attachmentPreview(attachments)
                : ChatMessagePreview.mediaWord(attachment, kind: Self.mediaKind(attachment))
        }
        if let preview = Self.kindPreview(kind) { return preview.label }
        return String(localized: .chatMessageReplyUnavailable)
    }

    private func glyph(_ name: String) -> some View {
        Image(systemName: name)
            .font(SharedStyle.Fonts.subheadline)
            .foregroundStyle(tint)
    }

    /// the square at the quote's leading side, as tall as its two lines
    private func tile(@ViewBuilder _ content: () -> some View) -> some View {
        let side = SharedStyle.Fonts.element(SharedStyle.isMac ? 32 : 36)
        return ZStack {
            tint.opacity(0.14)
            content()
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: SharedStyle.Space.x4, style: .continuous))
        .accessibilityHidden(true)
    }
}

extension ChatQuote {
    /// a file's kind as the chat list's glyph says it
    static func mediaKind(_ file: TackyAttachment) -> ChatMessagePreview.Kind {
        if file.kind == "voice" { return .voice }
        if file.isVideoNote || file.type == "video" || file.mime.lowercased().hasPrefix("video/") { return .video }
        if file.type == "image" { return .image }
        return .file
    }

    /// "Sticker", after its emoji when that is its name
    static func stickerQuote(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let word = String(localized: "Chat.message.reply.sticker", defaultValue: "Sticker")
        return ChatMessagePreview.isOneEmoji(trimmed) ? "\(trimmed) \(word)" : word
    }

    /// the glyph and the words for a quoted file of `reply_kind`; nil for words
    static func kindPreview(_ kind: String) -> (icon: String, label: String)? {
        let image = ChatMessagePreview.Kind.image.symbol
        let video = ChatMessagePreview.Kind.video.symbol
        switch kind {
        case "image": return (image, String(localized: "ChatsList.preview.picture", defaultValue: "Picture"))
        case "album": return (image, String(localized: "Chat.message.reply.album", defaultValue: "Album"))
        case "video": return (video, String(localized: "Chat.message.reply.video", defaultValue: "Video"))
        case "video_note": return (video, String(localized: "ChatsList.preview.videoNote", defaultValue: "Video message"))
        case "voice": return (ChatMessagePreview.Kind.voice.symbol, String(localized: "ChatsList.preview.voice", defaultValue: "Voice message"))
        case "audio": return (ChatMessagePreview.Kind.file.symbol, String(localized: "Chat.message.reply.audio", defaultValue: "Audio"))
        case "sticker": return ("face.smiling", String(localized: "Chat.message.reply.sticker", defaultValue: "Sticker"))
        case "file": return (ChatMessagePreview.Kind.file.symbol, String(localized: .chatAttachmentsFile))
        default: return nil
        }
    }
}
