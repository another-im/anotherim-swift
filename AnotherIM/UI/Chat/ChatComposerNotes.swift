import SwiftUI

/// Over the composer: the files still going up, each with its progress, or its error with Retry; the cross takes
/// one away.
struct ChatPendingUploads: View {
    let uploads: [PendingUpload]
    let onRetry: (PendingUpload) -> Void
    let onDismiss: (PendingUpload) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: SharedStyle.Space.x4) {
            ForEach(uploads) { upload in
                row(upload)
            }
        }
    }

    private func row(_ upload: PendingUpload) -> some View {
        HStack(spacing: SharedStyle.Space.x8) {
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
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            if upload.error != nil {
                glyphButton("arrow.clockwise", label: String(localized: "Chat.attachments.upload.retry", defaultValue: "Retry")) { onRetry(upload) }
            }
            glyphButton("xmark", label: String(localized: "Chat.attachments.upload.remove", defaultValue: "Remove")) { onDismiss(upload) }
        }
        .padding(.leading, SharedStyle.Space.x8)
    }

    private func glyphButton(_ systemImage: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(SharedStyle.Fonts.subheadline.weight(.semibold))
                .foregroundStyle(SharedStyle.Colors.Elements.active)
                .frame(minWidth: SharedStyle.Size.hitTarget, minHeight: SharedStyle.Size.hitTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// "N scheduled" over the composer while the chat has messages waiting to go, a pill; red with a warning when one
/// failed. A tap lists them.
struct ChatScheduledPill: View {
    @ObservedObject var schedule: ChatSchedule
    let action: () -> Void

    var body: some View {
        if !schedule.messages.isEmpty {
            let failed = schedule.messages.contains(where: \.isFailed)
            Button(action: action) {
                KitPill(
                    text: String(localized: "Chat.scheduled.chip", defaultValue: "\(schedule.messages.count) scheduled"),
                    systemImage: failed ? "exclamationmark.triangle" : "clock",
                    tint: failed ? SharedStyle.Colors.Status.red : nil
                )
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity)
            .accessibilityHint(String(localized: "Chat.scheduled.menu", defaultValue: "Scheduled messages"))
            .accessibilityIdentifier("chat.scheduled")
        }
    }
}
