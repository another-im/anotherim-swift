import SwiftUI
import UIKit

struct ChatScreenInputBox: View {
    @FocusState.Binding var isFocused: Bool
    let isEnabled: Bool
    let canAttach: Bool
    let allowsFileAttachments: Bool
    let autofocusAllowed: Bool
    let attachmentLimit: Int
    let attachments: [MessageAttachmentDraft]
    let isPreparingAttachments: Bool
    let editingMessage: MessageSnapshot?
    let replyingToMessage: MessageSnapshot?
    let replyPeerName: String
    let replyAttachmentStates: [String: AttachmentPresentationState]
    let onChanged: @MainActor (String) -> Void
    let onCancelEditing: @MainActor () -> Void
    let onCancelReplying: @MainActor () -> Void
    let onAddAttachments: @MainActor ([ChatAttachmentSelection]) async -> Void
    let onRemoveAttachment: @MainActor (MessageAttachmentDraft) -> Void
    let onPickerError: @MainActor (any Error) -> Void
    let onEdit: @MainActor (MessageSnapshot, String) async -> Bool
    let onReply: @MainActor (MessageSnapshot, String) async -> Bool
    let onSend: @MainActor (String) async -> Bool

    @State private var text = ""
    @State private var preservedText: String?
    @State private var isSending = false
    @State private var composerGeneration: UInt64 = 0
    @State private var showsAttachmentPicker = false
    @State private var selectedAttachments: [ChatAttachmentSelection] = []

    var body: some View {
        VStack(alignment: .leading, spacing: SharedStyle.Spacing.small) {
            if editingMessage != nil {
                editingHeader
            } else if let replyingToMessage {
                ChatReplyPreview(
                    author: replyingToMessage.direction == .outbound
                        ? String(localized: .chatMessageYou)
                        : replyPeerName,
                    quotedBody: replyingToMessage.body,
                    retracted: replyingToMessage.retracted,
                    attachments: replyingToMessage.attachments,
                    attachmentStates: replyAttachmentStates,
                    accentColor: SharedStyle.Colors.Elements.active,
                    action: nil
                )
            }
            if editingMessage == nil, replyingToMessage == nil {
                attachmentStrip
            }
            inputRow
        }
        .contentShape(Rectangle())
        .sheet(isPresented: $showsAttachmentPicker, onDismiss: commitAttachmentSelection) {
            ChatAttachmentPicker(
                selection: $selectedAttachments,
                selectionLimit: attachmentLimit,
                existingSelectionCount: attachments.count,
                allowsFiles: allowsFileAttachments,
                onError: onPickerError
            )
            .presentationDetents([.fraction(2.0 / 3.0), .large])
            .presentationDragIndicator(.visible)
        }
        .onAppear(perform: autofocusIfNeeded)
        .onChange(of: editingMessage?.localID) { previousID, currentID in
            composerGeneration &+= 1
            updateEditingState(previousID: previousID, currentID: currentID)
        }
        .onChange(of: replyingToMessage?.localID) { _, currentID in
            composerGeneration &+= 1
            if currentID != nil {
                isFocused = true
            }
        }
        .onChange(of: isEnabled) { _, isEnabled in
            if isEnabled {
                autofocusIfNeeded()
            } else {
                isFocused = false
            }
        }
    }
}

private extension ChatScreenInputBox {
    var editingHeader: some View {
        HStack(spacing: SharedStyle.Spacing.small) {
            Image(systemName: "pencil")
            Text(String(localized: .chatMessageEditing))
        }
        .font(SharedStyle.Fonts.sub1)
        .foregroundStyle(SharedStyle.Colors.Text.sub)
    }

    @ViewBuilder
    var attachmentStrip: some View {
        if !attachments.isEmpty || isPreparingAttachments {
            ScrollView(.horizontal) {
                LazyHStack(spacing: SharedStyle.Spacing.small) {
                    ForEach(attachments) { attachment in
                        AttachmentDraftPreview(
                            attachment: attachment,
                            isEnabled: !isSending && !isPreparingAttachments,
                            onRemove: {
                                onRemoveAttachment(attachment)
                            }
                        )
                    }
                    if isPreparingAttachments {
                        ProgressView()
                            .frame(width: 56, height: 56)
                            .materialBackground()
                    }
                }
            }
            .scrollIndicators(.hidden)
            .frame(height: 56)
        }
    }

    var inputRow: some View {
        HStack(alignment: .bottom, spacing: SharedStyle.Spacing.medium) {
            if editingMessage != nil {
                TextInputActionButton(
                    iconName: "xmark",
                    foregroundStyle: SharedStyle.Colors.Avatar.crimsonInk,
                    backgroundStyle: SharedStyle.Colors.Avatar.crimsonFill.opacity(0.22),
                    action: onCancelEditing
                )
                .disabled(isSending)
                .accessibilityLabel(.globalCancel)
            } else if replyingToMessage != nil {
                TextInputActionButton(
                    iconName: "xmark",
                    foregroundStyle: SharedStyle.Colors.Elements.active,
                    backgroundStyle: nil,
                    action: onCancelReplying
                )
                .disabled(isSending)
                .accessibilityLabel(.globalCancel)
            } else {
                TextInputActionButton(
                    iconName: "plus",
                    foregroundStyle: canOpenAttachmentPicker
                        ? SharedStyle.Colors.Elements.active
                        : SharedStyle.Colors.Elements.inactive,
                    backgroundStyle: nil,
                    action: openAttachmentPicker
                )
                .disabled(!canOpenAttachmentPicker)
            }

            TextField(
                "",
                text: textBinding,
                prompt: Text(String(localized: .chatTextfieldPrompt))
                    .foregroundStyle(SharedStyle.Colors.Shape.separator),
                axis: .vertical
            )
            .textFieldStyle(.plain)
            .font(SharedStyle.Fonts.body1)
            .foregroundStyle(SharedStyle.Colors.Text.main)
            .tint(SharedStyle.Colors.Shape.black)
            .focused($isFocused)
            .lineLimit(1 ... 10)
            .padding(.horizontal, SharedStyle.Padding.medium)
            .padding(.vertical, SharedStyle.Padding.small)
            .materialBackground()
            .disabled(!isEnabled)
            .opacity(isEnabled ? 1 : 0.45)
            .onChange(of: text) { _, value in
                onChanged(value)
            }

            TextInputActionButton(
                iconName: editingMessage != nil
                    ? "checkmark"
                    : (hasContent ? "paperplane.fill" : "paperplane"),
                foregroundStyle: editingMessage != nil
                    ? (canSend ? SharedStyle.Colors.Avatar.fernInk : SharedStyle.Colors.Elements.inactive)
                    : (canSend ? SharedStyle.Colors.Elements.active : SharedStyle.Colors.Elements.inactive),
                backgroundStyle: editingMessage == nil
                    ? nil
                    : SharedStyle.Colors.Avatar.fernFill.opacity(canSend ? 0.22 : 0.10),
                action: sendMessage
            )
            .disabled(!canSend)
        }
    }

    func autofocusIfNeeded() {
        guard autofocusAllowed, isEnabled else { return }
        withTransaction(Transaction(animation: nil)) {
            isFocused = true
        }
    }

    var textBinding: Binding<String> {
        Binding(
            get: { text },
            set: { value in
                guard !isSending else { return }
                text = value
            }
        )
    }

    var trimmedText: String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var hasContent: Bool {
        if editingMessage != nil || replyingToMessage != nil {
            return !trimmedText.isEmpty
        }
        return !trimmedText.isEmpty || !attachments.isEmpty
    }

    var canSend: Bool {
        guard isEnabled, !isSending, !isPreparingAttachments, hasContent else { return false }
        return attachments.count <= attachmentLimit
    }

    var canOpenAttachmentPicker: Bool {
        editingMessage == nil
            && replyingToMessage == nil
            && !isSending
            && canAttach
            && remainingAttachmentCount > 0
    }

    var remainingAttachmentCount: Int {
        max(0, attachmentLimit - attachments.count)
    }

    func openAttachmentPicker() {
        guard canOpenAttachmentPicker else { return }
        selectedAttachments = []
        showsAttachmentPicker = true
    }

    func commitAttachmentSelection() {
        let selected = selectedAttachments
        selectedAttachments = []
        guard !selected.isEmpty else { return }
        Task { @MainActor in
            await onAddAttachments(selected)
        }
    }

    func sendMessage() {
        guard canSend else { return }
        let message = trimmedText
        isSending = true
        Task { @MainActor in
            let generation = composerGeneration
            if let editingMessage {
                let edited = await onEdit(editingMessage, message)
                if edited, generation == composerGeneration {
                    onCancelEditing()
                }
            } else if let replyingToMessage {
                let replied = await onReply(replyingToMessage, message)
                if replied, generation == composerGeneration {
                    text = ""
                    onCancelReplying()
                }
            } else {
                let sent = await onSend(message)
                if sent, generation == composerGeneration {
                    text = ""
                }
            }
            isSending = false
        }
    }

    func updateEditingState(previousID: String?, currentID: String?) {
        switch (previousID, currentID) {
        case (nil, .some):
            preservedText = text
            text = editingMessage?.body ?? ""
            isFocused = true

        case (.some, .some):
            text = editingMessage?.body ?? ""
            isFocused = true

        case (.some, nil):
            text = preservedText ?? ""
            preservedText = nil

        case (nil, nil):
            break
        }
    }
}

private struct AttachmentDraftPreview: View {
    let attachment: MessageAttachmentDraft
    let isEnabled: Bool
    let onRemove: () -> Void

    var body: some View {
        Group {
            if attachment.isImage || attachment.isVideo {
                AttachmentDraftMediaPreview(attachment: attachment)
            } else {
                HStack(spacing: SharedStyle.Spacing.small) {
                    Image(systemName: "doc.fill")
                        .font(SharedStyle.Fonts.icon)
                        .foregroundStyle(SharedStyle.Colors.Elements.active)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(attachment.name)
                            .font(SharedStyle.Fonts.body3)
                            .foregroundStyle(SharedStyle.Colors.Text.main)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text(attachment.plainByteCount.formatted(.byteCount(style: .file)))
                            .font(SharedStyle.Fonts.sub1)
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                    }
                }
                .padding(.horizontal, SharedStyle.Padding.small)
                .frame(width: 168, height: 56, alignment: .leading)
            }
        }
        .materialBackground()
        .clipShape(RoundedRectangle(cornerRadius: SharedStyle.CornerRadius.default))
        .overlay(alignment: .topTrailing) {
            Button(action: onRemove) {
                Image(systemName: "xmark.circle.fill")
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(SharedStyle.Colors.Text.main, SharedStyle.Colors.Background.light)
                    .background(
                        Circle()
                            .fill(SharedStyle.Colors.Background.light)
                    )
            }
            .disabled(!isEnabled)
            .padding(2)
            .accessibilityLabel(.chatAttachmentsRemove)
        }
    }
}

private struct AttachmentDraftMediaPreview: View {
    let attachment: MessageAttachmentDraft

    var body: some View {
        ZStack {
            if let data = attachment.thumbnailData, let image = UIImage(data: data) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: attachment.isVideo ? "video.fill" : "photo.fill")
                    .foregroundStyle(SharedStyle.Colors.Elements.active)
            }
            if attachment.isVideo {
                Image(systemName: "play.fill")
                    .foregroundStyle(SharedStyle.Colors.Text.main)
                    .shadow(radius: 2)
            }
        }
        .frame(width: 56, height: 56)
        .clipped()
    }
}

private struct TextInputActionButton: View {
    let iconName: String
    let foregroundStyle: Color
    let backgroundStyle: Color?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: iconName)
                .font(SharedStyle.Fonts.icon)
                .foregroundStyle(foregroundStyle)
                .symbolRenderingMode(.monochrome)
                .contentShape(Rectangle())
        }
        .padding(SharedStyle.Padding.small)
        .background(
            backgroundStyle ?? .clear,
            in: RoundedRectangle(cornerRadius: SharedStyle.CornerRadius.medium)
        )
        .materialBackground()
    }
}
