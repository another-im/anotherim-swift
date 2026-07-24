import SwiftUI

struct ChatScreenAttachmentView: View {
    let attachments: [AttachmentSnapshot]
    let busyAttachmentIDs: Set<String>
    let onOpen: (AttachmentSnapshot) -> Void
    let onShare: (AttachmentSnapshot) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: UIConstants.Spacing.small) {
            ForEach(attachments) { attachment in
                Button {
                    onOpen(attachment)
                } label: {
                    HStack(spacing: UIConstants.Spacing.small) {
                        ZStack {
                            RoundedRectangle(cornerRadius: UIConstants.CornerRadius.default)
                                .fill(Color.Material.Elements.inactive.opacity(0.18))
                            Image(systemName: attachment.iconName)
                                .font(.title2)
                                .foregroundStyle(Color.Material.Elements.active)
                        }
                        .frame(width: 52, height: 52)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(attachment.displayName)
                                .font(.body3)
                                .foregroundStyle(Color.Material.Text.main)
                                .lineLimit(2)
                                .truncationMode(.middle)

                            Text(attachment.statusText)
                                .font(.sub1)
                                .foregroundStyle(attachment.hasFailed ? Color.Rainbow.red800 : Color.Material.Text.sub)
                                .lineLimit(1)
                        }

                        Spacer(minLength: 0)
                        accessory(attachment)
                    }
                    .frame(width: 216, alignment: .leading)
                }
                .buttonStyle(.plain)
                .disabled(!attachment.canActivate || busyAttachmentIDs.contains(attachment.attachmentID))
                .contextMenu {
                    if attachment.localAvailable {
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

    @ViewBuilder
    private func accessory(_ attachment: AttachmentSnapshot) -> some View {
        if busyAttachmentIDs.contains(attachment.attachmentID) || attachment.isWorking {
            ProgressView()
                .controlSize(.small)
        } else if attachment.hasFailed {
            Image(systemName: "exclamationmark.circle.fill")
                .foregroundStyle(Color.Rainbow.red800)
        } else if !attachment.localAvailable, attachment.remoteAvailable {
            Image(systemName: "arrow.down.circle.fill")
                .foregroundStyle(Color.Material.Elements.active)
        } else {
            Image(systemName: "chevron.right")
                .foregroundStyle(Color.Material.Elements.inactive)
        }
    }
}

private extension AttachmentSnapshot {
    var displayName: String {
        let value = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return value.isEmpty ? L10n.Chat.Attachments.file : value
    }

    var iconName: String {
        guard let mediaType = mediaType?.lowercased() else { return "doc.fill" }
        if mediaType.hasPrefix("image/") { return "photo.fill" }
        if mediaType.hasPrefix("video/") { return "video.fill" }
        if mediaType.hasPrefix("audio/") { return "waveform" }
        if mediaType == "application/pdf" { return "doc.richtext.fill" }
        return "doc.fill"
    }

    var canActivate: Bool {
        !isWorking && (localAvailable || remoteAvailable || hasFailed)
    }

    var isWorking: Bool {
        preparation == .pending
            || transfer == .uploadPending
            || transfer == .downloadPending
            || storage == .preparing
    }

    var hasFailed: Bool {
        preparation == .failed
            || transfer == .failed
            || storage == .corrupt
            || metadataTrust == .mismatch
            || failureStage != .none
    }

    var statusText: String {
        if hasFailed { return L10n.Chat.Attachments.failed }
        if transfer == .downloadPending { return L10n.Chat.Attachments.downloading }
        if preparation == .pending || transfer == .uploadPending || storage == .preparing {
            return L10n.Chat.Attachments.preparing
        }
        let byteCount = plainByteCount > 0 ? plainByteCount : cipherByteCount
        return ByteCountFormatter.string(fromByteCount: byteCount, countStyle: .file)
    }
}
