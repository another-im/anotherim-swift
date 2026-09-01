import SwiftUI
import UIKit

struct ChatScreenAttachmentView: View {
    let attachments: [AttachmentSnapshot]
    let states: [String: AttachmentPresentationState]
    let busyAttachmentIDs: Set<String>
    let onOpen: (AttachmentSnapshot) -> Void
    let onShare: (AttachmentSnapshot) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: SharedStyle.Spacing.small) {
            ForEach(attachments) { attachment in
                let state = states[attachment.attachmentID] ?? .remote(attachment)
                Button {
                    onOpen(attachment)
                } label: {
                    preview(attachment, state: state)
                }
                .buttonStyle(.plain)
                .disabled(busyAttachmentIDs.contains(attachment.attachmentID))
                .contextMenu {
                    if state.phase == .available {
                        Button(String(localized: .chatAttachmentsOpen), systemImage: "eye") {
                            onOpen(attachment)
                        }
                        Button(String(localized: .chatAttachmentsShare), systemImage: "square.and.arrow.up") {
                            onShare(attachment)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func preview(_ attachment: AttachmentSnapshot, state: AttachmentPresentationState) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: SharedStyle.CornerRadius.default)
                .fill(SharedStyle.Colors.Elements.inactive.opacity(0.18))

            if let data = state.thumbnailData, let image = UIImage(data: data) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
            } else {
                VStack(spacing: SharedStyle.Spacing.small) {
                    Image(systemName: iconName(state.mediaType))
                        .font(.largeTitle)
                        .foregroundStyle(SharedStyle.Colors.Elements.active)

                    if !state.name.isEmpty {
                        Text(state.name)
                            .font(SharedStyle.Fonts.body3)
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                            .lineLimit(2)
                            .truncationMode(.middle)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, SharedStyle.Padding.small)
                    }
                }
            }

            transferOverlay(attachment, state: state)
        }
        .frame(maxWidth: .infinity)
        .aspectRatio(aspectRatio(attachment, state: state), contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: SharedStyle.CornerRadius.default))
    }

    @ViewBuilder
    private func transferOverlay(_ attachment: AttachmentSnapshot, state: AttachmentPresentationState) -> some View {
        if busyAttachmentIDs.contains(attachment.attachmentID) || state.phase == .downloading {
            ProgressView()
                .controlSize(.regular)
                .padding(10)
                .background(.black.opacity(0.28), in: Circle())
                .tint(.white)
        } else if state.phase == .failed {
            Image(systemName: "exclamationmark.circle.fill")
                .font(.title2)
                .foregroundStyle(SharedStyle.Colors.Status.red)
                .padding(10)
                .background(.black.opacity(0.28), in: Circle())
        } else if state.phase == .remote {
            Image(systemName: "arrow.down.circle.fill")
                .font(.title2)
                .foregroundStyle(.white)
                .padding(10)
                .background(.black.opacity(0.28), in: Circle())
        }
    }

    private func aspectRatio(_ attachment: AttachmentSnapshot, state: AttachmentPresentationState) -> CGFloat {
        if let data = state.thumbnailData, let image = UIImage(data: data), image.size.height > 0 {
            return image.size.width / image.size.height
        }
        if attachment.width > 0, attachment.height > 0 {
            return CGFloat(attachment.width) / CGFloat(attachment.height)
        }
        return 4.0 / 3.0
    }

    private func iconName(_ mediaType: String?) -> String {
        guard let mediaType = mediaType?.lowercased() else { return "doc.fill" }
        if mediaType.hasPrefix("image/") { return "photo.fill" }
        if mediaType.hasPrefix("video/") { return "video.fill" }
        if mediaType.hasPrefix("audio/") { return "waveform" }
        if mediaType == "application/pdf" { return "doc.richtext.fill" }
        return "doc.fill"
    }
}
