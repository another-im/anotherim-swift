import SwiftUI

/// The files this chat is still sending, above the composer: a bar while the upload runs, the reason and Retry /
/// Remove once it failed. The row itself arrives in the timeline when the backend has sent the share.
struct ChatPendingUploadsView: View {
    let uploads: [PendingUpload]
    let onRetry: (PendingUpload) -> Void
    let onDismiss: (PendingUpload) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: SharedStyle.Space.x4) {
            ForEach(uploads) { upload in
                HStack(spacing: SharedStyle.Space.x12) {
                    Image(systemName: upload.error == nil ? "arrow.up.circle" : "exclamationmark.circle")
                        .font(SharedStyle.Fonts.body)
                        .foregroundStyle(upload.error == nil ? SharedStyle.Colors.Text.sub : SharedStyle.Colors.Status.red)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: SharedStyle.Space.x2) {
                        Text(upload.name)
                            .font(SharedStyle.Fonts.subheadline)
                            .foregroundStyle(SharedStyle.Colors.Text.main)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if let error = upload.error {
                            Text(error)
                                .font(SharedStyle.Fonts.caption)
                                .foregroundStyle(SharedStyle.Colors.Status.red)
                                .lineLimit(2)
                        } else {
                            ProgressView(value: min(1, max(0, upload.fraction)))
                                .tint(SharedStyle.Colors.Elements.active)
                        }
                    }
                    Spacer(minLength: 0)
                    if upload.error != nil {
                        KitBarButton(
                            systemImage: "arrow.clockwise",
                            label: String(localized: "Chat.attachments.upload.retry", defaultValue: "Retry")
                        ) { onRetry(upload) }
                    }
                    KitBarButton(
                        systemImage: "xmark",
                        label: String(localized: "Chat.attachments.upload.remove", defaultValue: "Remove"),
                        tint: SharedStyle.Colors.Text.sub
                    ) { onDismiss(upload) }
                }
            }
        }
    }
}
