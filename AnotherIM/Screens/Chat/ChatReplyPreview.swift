import SwiftUI
import UIKit

/// The quote of the message a row answers (XEP-0461): the author, the first
/// lines of the body, and the thumbnail of its first attachment when the
/// message carried one (XEP-0264, a `data:` URI in `thumb`). In a bubble
/// it is anotherim-js's quote: a bar at the left, the author over one line
/// of the body, no card (`quoteInk`, the body's colour); over the composer,
/// a card.
struct ChatReplyPreview: View {
    let author: String
    let quotedBody: String?
    let retracted: Bool
    let attachments: [TackyAttachment]
    let accentColor: Color
    var quoteInk: Color?
    let action: (() -> Void)?

    var body: some View {
        Group {
            if let action {
                Button(action: action) {
                    content
                }
                .buttonStyle(.plain)
            } else {
                content
            }
        }
    }
}

private extension ChatReplyPreview {
    @ViewBuilder
    var content: some View {
        if let quoteInk {
            quote(ink: quoteInk)
        } else {
            card
        }
    }

    func quote(ink: Color) -> some View {
        HStack(alignment: .center, spacing: 8) {
            if let attachment = previewAttachment {
                attachmentPreview(attachment)
            }

            VStack(alignment: .leading, spacing: 0) {
                Text(author)
                    .font(SharedStyle.Fonts.body1semibold)
                    .foregroundStyle(accentColor)
                    .lineLimit(1)

                Text(previewText)
                    .font(SharedStyle.Fonts.body1)
                    .foregroundStyle(ink)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        .padding(.leading, 8)
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(accentColor)
                .frame(width: 3)
        }
        .contentShape(Rectangle())
    }

    var card: some View {
        HStack(alignment: .center, spacing: SharedStyle.Spacing.small) {
            if let attachment = previewAttachment {
                attachmentPreview(attachment)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: SharedStyle.Spacing.small) {
                    Image(systemName: "arrowshape.turn.up.left")
                    Text(author)
                        .lineLimit(1)
                }
                .font(SharedStyle.Fonts.sub1)
                .foregroundStyle(accentColor)

                HStack(alignment: .top, spacing: SharedStyle.Spacing.small) {
                    if retracted {
                        Image(systemName: "trash")
                    }
                    Text(previewText)
                        .lineLimit(3)
                        .truncationMode(.tail)
                        .multilineTextAlignment(.leading)
                }
                .font(SharedStyle.Fonts.body3)
                .foregroundStyle(retracted ? SharedStyle.Colors.Chat.systemText : SharedStyle.Colors.Text.main)
            }
        }
        .padding(SharedStyle.Padding.small)
        .background(
            RoundedRectangle(cornerRadius: SharedStyle.CornerRadius.default)
                .fill(SharedStyle.Colors.Chat.quoteBg)
        )
        .contentShape(Rectangle())
    }

    var previewAttachment: TackyAttachment? {
        retracted ? nil : attachments.first
    }

    var previewText: String {
        if retracted {
            return String(localized: .chatMessageDeleted)
        }
        if let quotedBody {
            let trimmedBody = quotedBody.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedBody.isEmpty {
                return trimmedBody
            }
        }
        if let attachment = previewAttachment {
            let preview = ChatMessagePreview.attachmentPreview([attachment])
            return preview.isEmpty ? String(localized: .chatMessageReplyAttachment) : preview
        }
        return String(localized: .chatMessageReplyUnavailable)
    }

    @ViewBuilder
    func attachmentPreview(_ attachment: TackyAttachment) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: SharedStyle.CornerRadius.default)
                .fill(accentColor.opacity(0.12))

            if let image = ChatThumbnail.image(fromDataURI: attachment.thumb) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: attachmentIconName(attachment))
                    .font(SharedStyle.Fonts.body2)
                    .foregroundStyle(accentColor)
            }

            if attachments.count > 1 {
                Text("+\(attachments.count - 1)")
                    .font(SharedStyle.Fonts.sub2)
                    .foregroundStyle(.white)
                    .padding(4)
                    .background(.black.opacity(0.55), in: Capsule())
                    .padding(3)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            }
        }
        .frame(width: 44, height: 44)
        .clipShape(RoundedRectangle(cornerRadius: SharedStyle.CornerRadius.default))
    }

    func attachmentIconName(_ attachment: TackyAttachment) -> String {
        if attachment.isVoiceNote { return "waveform" }
        if attachment.isImage { return "photo.fill" }
        if attachment.isVideo { return "video.fill" }
        if attachment.isAudio { return "waveform" }
        if attachment.mime.lowercased() == "application/pdf" { return "doc.richtext.fill" }
        return "doc.fill"
    }
}

/// The XEP-0264 thumbnail a row carries, decoded from its `data:` URI.
enum ChatThumbnail {
    static func image(fromDataURI uri: String) -> UIImage? {
        guard uri.hasPrefix("data:"), let comma = uri.firstIndex(of: ",") else { return nil }
        let header = uri[uri.startIndex..<comma]
        guard header.contains(";base64") else { return nil }
        let payload = String(uri[uri.index(after: comma)...])
        guard let data = Data(base64Encoded: payload, options: [.ignoreUnknownCharacters]) else { return nil }
        return UIImage(data: data)
    }
}
