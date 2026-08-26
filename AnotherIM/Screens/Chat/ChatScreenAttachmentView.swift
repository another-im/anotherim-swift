import SwiftUI
import UIKit

struct ChatScreenAttachmentView: View {
    let attachments: [AttachmentSnapshot]
    let states: [String: AttachmentPresentationState]
    let busyAttachmentIDs: Set<String>
    let onOpen: (AttachmentSnapshot) -> Void
    let onShare: (AttachmentSnapshot) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: UIConstants.Spacing.small) {
            ForEach(attachments) { attachment in
                let state = states[attachment.attachmentID] ?? .remote(attachment)
                Button {
                    onOpen(attachment)
                } label: {
                    HStack(spacing: UIConstants.Spacing.small) {
                        preview(state)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(state.name)
                                .font(.body3)
                                .foregroundStyle(Color.Material.Text.main)
                                .lineLimit(2)
                                .truncationMode(.middle)

                            Text(statusText(state))
                                .font(.sub1)
                                .foregroundStyle(
                                    state.phase == .failed
                                        ? Color.Status.red
                                        : Color.Material.Text.sub
                                )
                                .lineLimit(1)
                        }

                        Spacer(minLength: 0)
                        accessory(attachment, state: state)
                    }
                    .frame(width: 216, alignment: .leading)
                }
                .buttonStyle(.plain)
                .disabled(busyAttachmentIDs.contains(attachment.attachmentID))
                .contextMenu {
                    if state.phase == .available {
                        Button(L10n.Chat.Attachments.open, systemImage: "eye") {
                            onOpen(attachment)
                        }
                        Button(L10n.Chat.Attachments.share, systemImage: "square.and.arrow.up") {
                            onShare(attachment)
                        }
                    }
                }
            }
        }
    }

    private func preview(_ state: AttachmentPresentationState) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: UIConstants.CornerRadius.default)
                .fill(Color.Material.Elements.inactive.opacity(0.18))
            if let data = state.thumbnailData, let image = UIImage(data: data) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: iconName(state.mediaType))
                    .font(.title2)
                    .foregroundStyle(Color.Material.Elements.active)
            }
        }
        .frame(width: 52, height: 52)
        .clipShape(RoundedRectangle(cornerRadius: UIConstants.CornerRadius.default))
    }

    @ViewBuilder
    private func accessory(_ attachment: AttachmentSnapshot, state: AttachmentPresentationState) -> some View {
        if busyAttachmentIDs.contains(attachment.attachmentID) || state.phase == .downloading {
            ProgressView()
                .controlSize(.small)
        } else if state.phase == .failed {
            Image(systemName: "exclamationmark.circle.fill")
                .foregroundStyle(Color.Status.red)
        } else if state.phase == .remote {
            Image(systemName: "arrow.down.circle.fill")
                .foregroundStyle(Color.Material.Elements.active)
        } else {
            Image(systemName: "chevron.right")
                .foregroundStyle(Color.Material.Elements.inactive)
        }
    }

    private func statusText(_ state: AttachmentPresentationState) -> String {
        switch state.phase {
        case .downloading:
            return L10n.Chat.Attachments.downloading

        case .failed:
            return L10n.Chat.Attachments.failed

        case .remote, .available:
            guard state.byteCount >= 0 else {
                return state.mediaType ?? ""
            }
            return ByteCountFormatter.string(
                fromByteCount: state.byteCount,
                countStyle: .file
            )
        }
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
