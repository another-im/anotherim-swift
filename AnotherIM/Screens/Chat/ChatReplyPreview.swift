import SwiftUI
import UIKit

struct ChatReplyPreview: View {
    let author: String
    let quotedBody: String?
    let retracted: Bool
    let attachments: [AttachmentSnapshot]
    let attachmentStates: [String: AttachmentPresentationState]
    let accentColor: Color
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
    var content: some View {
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
                .fill(accentColor.opacity(0.10))
        )
        .overlay(alignment: .leading) {
            RoundedRectangle(cornerRadius: 2)
                .fill(accentColor.opacity(0.75))
                .frame(width: 3)
                .padding(.vertical, 4)
        }
        .contentShape(Rectangle())
    }

    var previewAttachment: AttachmentSnapshot? {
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
            let state = attachmentStates[attachment.attachmentID]
            if let stateName = state?.name, !stateName.isEmpty {
                return stateName
            }
            if let attachmentName = attachment.name, !attachmentName.isEmpty {
                return attachmentName
            }
            return String(localized: .chatMessageReplyAttachment)
        }
        return String(localized: .chatMessageReplyUnavailable)
    }

    @ViewBuilder
    func attachmentPreview(_ attachment: AttachmentSnapshot) -> some View {
        let state = attachmentStates[attachment.attachmentID]
        ZStack {
            RoundedRectangle(cornerRadius: SharedStyle.CornerRadius.default)
                .fill(accentColor.opacity(0.12))

            if
                let data = state?.thumbnailData,
                let image = UIImage(data: data)
            {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: attachmentIconName(state?.mediaType ?? attachment.mediaType))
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

    func attachmentIconName(_ mediaType: String?) -> String {
        guard let mediaType = mediaType?.lowercased() else { return "doc.fill" }
        if mediaType.hasPrefix("image/") { return "photo.fill" }
        if mediaType.hasPrefix("video/") { return "video.fill" }
        if mediaType.hasPrefix("audio/") { return "waveform" }
        if mediaType == "application/pdf" { return "doc.richtext.fill" }
        return "doc.fill"
    }
}
