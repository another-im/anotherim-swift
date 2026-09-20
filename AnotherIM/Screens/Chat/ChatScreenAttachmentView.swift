import SwiftUI
import UIKit

struct ChatScreenAttachmentView: View {
    let attachments: [AttachmentSnapshot]
    let states: [String: AttachmentPresentationState]
    let busyAttachmentIDs: Set<String>
    let onOpen: (AttachmentSnapshot) -> Void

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

struct ChatScreenPendingAttachmentView: View {
    let send: AttachmentSendPresentation
    let canRetry: Bool
    let onRetry: () -> Void

    var body: some View {
        HStack(alignment: .bottom, spacing: SharedStyle.Spacing.small) {
            Spacer(minLength: 0)

            VStack(alignment: .trailing, spacing: 0) {
                VStack(alignment: .leading, spacing: SharedStyle.Spacing.small) {
                    ForEach(send.attachments) { attachment in
                        preview(attachment)
                    }
                }
                .padding(.init(top: 8, leading: 10, bottom: 6, trailing: 10))

                Text(send.createdAt, style: .time)
                    .font(SharedStyle.Fonts.sub1)
                    .foregroundStyle(SharedStyle.Colors.Chat.outboundAttr)
                    .opacity(0.7)
                    .padding(.init(top: 0, leading: 10, bottom: 8, trailing: 10))
            }
            .background {
                LinearGradient(
                    colors: [
                        SharedStyle.Colors.Chat.outboundStartGradient,
                        SharedStyle.Colors.Chat.outboundEndGradient
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
            .clipShape(
                UnevenRoundedRectangle(
                    topLeadingRadius: SharedStyle.CornerRadius.default,
                    bottomLeadingRadius: SharedStyle.CornerRadius.default,
                    bottomTrailingRadius: 0,
                    topTrailingRadius: SharedStyle.CornerRadius.default
                )
            )
            .frame(maxWidth: UIScreen.main.bounds.width * 0.70, alignment: .trailing)
        }
        .padding(.horizontal, SharedStyle.Padding.small)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    private func preview(_ attachment: MessageAttachmentDraft) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: SharedStyle.CornerRadius.default)
                .fill(SharedStyle.Colors.Elements.inactive.opacity(0.18))

            if let data = attachment.thumbnailData, let image = UIImage(data: data) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
            } else {
                VStack(spacing: SharedStyle.Spacing.small) {
                    Image(systemName: iconName(attachment.mediaType))
                        .font(.largeTitle)
                        .foregroundStyle(SharedStyle.Colors.Elements.active)

                    Text(attachment.name)
                        .font(SharedStyle.Fonts.body3)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, SharedStyle.Padding.small)
                }
            }

            if send.phase == .failed {
                Button(action: onRetry) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.title2)
                        .foregroundStyle(SharedStyle.Colors.Status.red)
                        .padding(10)
                        .background(.black.opacity(0.28), in: Circle())
                }
                .buttonStyle(.plain)
                .disabled(!canRetry)
                .accessibilityLabel(
                    String(localized: .chatMessageActionsRetry)
                )
            } else {
                ProgressView()
                    .controlSize(.regular)
                    .padding(10)
                    .background(.black.opacity(0.28), in: Circle())
                    .tint(.white)
            }
        }
        .frame(maxWidth: .infinity)
        .aspectRatio(aspectRatio(attachment), contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: SharedStyle.CornerRadius.default))
    }

    private func aspectRatio(_ attachment: MessageAttachmentDraft) -> CGFloat {
        guard attachment.width > 0, attachment.height > 0 else { return 4.0 / 3.0 }
        return CGFloat(attachment.width) / CGFloat(attachment.height)
    }

    private func iconName(_ mediaType: String) -> String {
        if mediaType.hasPrefix("image/") { return "photo.fill" }
        if mediaType.hasPrefix("video/") { return "video.fill" }
        if mediaType.hasPrefix("audio/") { return "waveform" }
        if mediaType == "application/pdf" { return "doc.richtext.fill" }
        return "doc.fill"
    }
}
