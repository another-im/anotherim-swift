import SwiftUI
import UIKit

/// The quote of the message a row answers (XEP-0461), as Telegram draws
/// one: a bar in the author's colour down the leading edge over a wash of
/// it, the author's name in that colour, a line or two of the quoted words
/// a step below the body, and a small square of the quoted file -- its
/// thumbnail (XEP-0264, a `data:` URI in `thumb`) when the row has one,
/// else the chat list's glyph for its kind. One design for every bubble,
/// theirs and ours, and for the composer's banner; no arrow, the bar says
/// it is a quote. A sent row's quote has no attachments of its own, only
/// libtacky's `reply_kind`, which gives the glyph and, with no caption or
/// name, the words; the bubble passes the target's files where the window
/// holds it.
struct ChatReplyPreview: View {
    let author: String
    let quotedBody: String?
    let retracted: Bool
    let attachments: [TackyAttachment]
    var kind: String = ""
    /// A glyph before the quote, outside it: the composer's banner says a
    /// reply's arrow or a forward's. None in a bubble.
    var leadingIcon: String?
    /// The bar, the name and the wash under them: the author's colour, or
    /// the accent (`outboundQuote` on our own bubble).
    let accentColor: Color
    /// The quoted words: the bubble's own words' colour.
    var textColor: Color = SharedStyle.Colors.Text.main
    let action: (() -> Void)?
    /// the composer's banner: a cross after the quote takes it away
    var onClose: (() -> Void)?
    var closeDisabled = false
    /// what it reads aloud, where it is not a reply
    var accessibilityText: String?

    /// The bar's width; the corners are the kit's small radius, as anything inside a bubble's margins (style guide 4).
    static let barWidth: CGFloat = 3

    var body: some View {
        // in the composer the icon, the quote and the cross stand in the input row's columns
        let spacing = onClose == nil ? SharedStyle.Space.x8 : SharedStyle.Space.x6
        HStack(spacing: spacing) {
            HStack(spacing: spacing) {
                if let leadingIcon {
                    Image(systemName: leadingIcon)
                        .font(SharedStyle.Fonts.callout)
                        .foregroundStyle(accentColor)
                        .modifier(ComposerColumn(isComposer: onClose != nil))
                        .accessibilityHidden(true)
                }
                if let action {
                    Button(action: action) {
                        quote
                    }
                    .buttonStyle(.plain)
                } else {
                    quote
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(accessibilityText ?? String(localized: "Chat.message.reply.accessibility", defaultValue: "Reply to \(author): \(previewText)"))
            if let onClose {
                // the send button's square, so the cross stands over it
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(SharedStyle.Fonts.callout.weight(.semibold))
                        .foregroundStyle(SharedStyle.Colors.Elements.active)
                        .modifier(ComposerColumn(isComposer: true))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(closeDisabled)
                .accessibilityLabel(.globalCancel)
            }
        }
    }
}

private extension ChatReplyPreview {
    var quote: some View {
        HStack(spacing: SharedStyle.Space.x8) {
            if let attachment = previewAttachment {
                attachmentPreview(attachment)
            } else if let kindPreview {
                tile {
                    Image(systemName: kindPreview.icon)
                        .font(SharedStyle.Fonts.subheadline)
                        .foregroundStyle(accentColor)
                }
            }

            VStack(alignment: .leading, spacing: SharedStyle.Space.x2) {
                Text(author)
                    .font(SharedStyle.Fonts.subheadline.weight(.semibold))
                    .foregroundStyle(accentColor)
                    .lineLimit(1)

                Text(previewText)
                    .font(SharedStyle.Fonts.subheadline)
                    .foregroundStyle(retracted ? SharedStyle.Colors.Chat.systemText : textColor)
                    .lineLimit(2)
                    .truncationMode(.tail)
                    .multilineTextAlignment(.leading)
            }
        }
        .padding(.leading, Self.barWidth + SharedStyle.Space.x6)
        .padding(.trailing, SharedStyle.Space.x8)
        .padding(.vertical, SharedStyle.Space.x4)
        // The bubble's width, not the words': the bubble's column lays the
        // quote out as it does the foot line (`ChatBubbleColumn`).
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(accentColor.opacity(0.14))
        .overlay(alignment: .leading) {
            accentColor.frame(width: Self.barWidth)
        }
        .clipShape(RoundedRectangle(cornerRadius: SharedStyle.Radius.small, style: .continuous))
        .contentShape(Rectangle())
    }

    var previewAttachment: TackyAttachment? {
        retracted ? nil : attachments.first
    }

    var kindPreview: (icon: String, label: String)? {
        retracted ? nil : Self.kindPreview(kind)
    }

    var previewText: String {
        if retracted {
            return String(localized: .chatMessageDeleted)
        }
        // A sticker: its emoji and "Sticker" (anotherim-js `stickerQuote`),
        // in a bubble's quote and in the composer's banner alike.
        if kind == "sticker" || previewAttachment?.isSticker == true {
            return Self.stickerQuote(quotedBody ?? "")
        }
        // libtacky quotes a spoiler by its hint alone
        if kind == "spoiler" {
            return ChatMessagePreview.spoilerWord(quotedBody ?? "")
        }
        if let quotedBody {
            let trimmedBody = quotedBody.trimmingCharacters(in: .whitespacesAndNewlines)
            // An action (XEP-0245) is quoted as it is drawn, "* who rest"
            // (anotherim-js `quoteParts`).
            if trimmedBody.hasPrefix("/me ") {
                return "* \(author) \(trimmedBody.dropFirst(4))"
            }
            if !trimmedBody.isEmpty {
                return trimmedBody
            }
        }
        if let attachment = previewAttachment {
            if attachments.count > 1 {
                return ChatMessagePreview.attachmentPreview(attachments)
            }
            return ChatMessagePreview.mediaWord(attachment, kind: Self.mediaKind(attachment))
        }
        if let kindPreview {
            return kindPreview.label
        }
        return String(localized: .chatMessageReplyUnavailable)
    }

    /// The square at the quote's leading side, as tall as its two lines.
    func tile(@ViewBuilder _ content: () -> some View) -> some View {
        ZStack {
            accentColor.opacity(0.14)
            content()
        }
        .frame(width: Self.tileSide, height: Self.tileSide)
        .clipShape(RoundedRectangle(cornerRadius: SharedStyle.Space.x4, style: .continuous))
        .accessibilityHidden(true)
    }

    static var tileSide: CGFloat {
        SharedStyle.Fonts.element(SharedStyle.isMac ? 32 : 36)
    }

    func attachmentPreview(_ attachment: TackyAttachment) -> some View {
        tile {
            if let image = AttachmentThumbCache.thumb(attachment) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: Self.tileSide, height: Self.tileSide)
            } else {
                Image(systemName: Self.mediaKind(attachment).symbol)
                    .font(SharedStyle.Fonts.subheadline)
                    .foregroundStyle(accentColor)
            }
        }
    }
}

extension ChatReplyPreview {
    /// A file's kind as the chat list's glyph says it (`ChatMessagePreview.kind`).
    static func mediaKind(_ file: TackyAttachment) -> ChatMessagePreview.Kind {
        if file.kind == "voice" { return .voice }
        if file.isVideoNote || file.type == "video" || file.mime.lowercased().hasPrefix("video/") { return .video }
        if file.type == "image" { return .image }
        return .file
    }

    /// A quoted sticker: "Sticker", after its emoji when that is its name
    /// (`name`: the sticker row's body, or libtacky's `reply_body` for one).
    static func stickerQuote(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let word = String(localized: "Chat.message.reply.sticker", defaultValue: "Sticker")
        return ChatMessagePreview.isOneEmoji(trimmed) ? "\(trimmed) \(word)" : word
    }

    /// The glyph and the words for a quoted file of `reply_kind`, nil for
    /// words: the chat list's glyphs and words (anotherim-js `quoteParts`).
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
        case "spoiler": return ("eye.slash", String(localized: "Chat.spoiler", defaultValue: "Spoiler"))
        default: return nil
        }
    }
}

/// the width of a composer button, so what stands over one is centred on it
private struct ComposerColumn: ViewModifier {
    let isComposer: Bool

    func body(content: Content) -> some View {
        if isComposer {
            content
                .composerGlyphFrame()
                .padding(.horizontal, SharedStyle.Composer.buttonPadding)
        } else {
            content
        }
    }
}
