import SwiftUI
import UIKit

/// The composer: the text field over the chat's draft (a binding into the
/// view model, so a draft from another device can land in it), the
/// attachment picker, the reply banner, the edit mode, and the OMEMO
/// padlock (F2: drawn once the state is known, tap toggles, a long press
/// opens the keys).
struct ChatScreenInputBox: View {
    @FocusState.Binding var isFocused: Bool
    /// The chat's draft (NOTIFY.md §3); edits go through the view model's `setDraftText`.
    @Binding var text: String
    let isEnabled: Bool
    let canAttach: Bool
    let allowsFileAttachments: Bool
    let autofocusAllowed: Bool
    let attachmentLimit: Int
    let editingMessage: TackyMessage?
    let replyingToMessage: TackyMessage?
    /// The name the reply banner gives the quoted author ("You" for our own).
    let replyAuthorName: (TackyMessage) -> String
    /// `nil` hides the padlock (not a 1:1, or not known yet).
    let encryptionEnabled: Bool?
    let onToggleEncryption: @MainActor () -> Void
    let onOpenSecurity: @MainActor () -> Void
    let onCancelEditing: @MainActor () -> Void
    let onCancelReplying: @MainActor () -> Void
    let onAddAttachments: @MainActor ([PickedAttachment]) async -> Void
    let onPickerError: @MainActor (any Error) -> Void
    let onEdit: @MainActor (TackyMessage, String) async -> Bool
    /// The words, the reply, and whether it goes without sound.
    let onSend: @MainActor (String, TackyMessage?, Bool) async -> Bool

    @State private var editText = ""
    @State private var isSending = false
    @State private var composerGeneration: UInt64 = 0
    @State private var showsAttachmentPicker = false
    @State private var selectedAttachments: [PickedAttachment] = []

    var body: some View {
        VStack(alignment: .leading, spacing: SharedStyle.Spacing.small) {
            if editingMessage != nil {
                editingHeader
            } else if let replyingToMessage {
                ChatReplyPreview(
                    author: replyingToMessage.isOutgoing ? String(localized: .chatMessageYou) : replyAuthorName(replyingToMessage),
                    quotedBody: replyingToMessage.body,
                    retracted: replyingToMessage.retracted,
                    attachments: replyingToMessage.attachments,
                    accentColor: SharedStyle.Colors.Elements.active,
                    action: nil
                )
            }
            ComposerLinkPreviewChip(text: text, isEditing: editingMessage != nil)
            inputRow
        }
        .contentShape(Rectangle())
        .sheet(isPresented: $showsAttachmentPicker, onDismiss: commitAttachmentSelection) {
            ChatAttachmentPicker(
                selection: $selectedAttachments,
                selectionLimit: attachmentLimit,
                existingSelectionCount: 0,
                allowsFiles: allowsFileAttachments,
                onError: onPickerError
            )
            .presentationDetents([.fraction(2.0 / 3.0), .large])
            .presentationDragIndicator(.visible)
        }
        .onAppear(perform: autofocusIfNeeded)
        .onChange(of: editingMessage?.timestamp) { previous, current in
            composerGeneration &+= 1
            updateEditingState(previous: previous, current: current)
        }
        .onChange(of: replyingToMessage?.timestamp) { _, current in
            composerGeneration &+= 1
            if current != nil {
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
            if editingMessage?.isCaptioned == true {
                Text(String(localized: "Chat.message.editingCaption", defaultValue: "Editing the caption"))
            } else {
                Text(String(localized: .chatMessageEditing))
            }
        }
        .font(SharedStyle.Fonts.sub1)
        .foregroundStyle(SharedStyle.Colors.Text.sub)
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

            if let encryptionEnabled, editingMessage == nil {
                encryptionButton(enabled: encryptionEnabled)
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
                action: { sendMessage() }
            )
            .disabled(!canSend)
            .contextMenu {
                // A long press: the same words, with no sound at the other end (urn:tacky:silent:0).
                if editingMessage == nil, canSend {
                    Button(
                        String(localized: "Chat.send.silent", defaultValue: "Send without sound"),
                        systemImage: "bell.slash"
                    ) {
                        sendMessage(silent: true)
                    }
                }
            }
        }
    }

    /// F2: the per-chat OMEMO switch. Tap toggles, a long press opens the keys.
    func encryptionButton(enabled: Bool) -> some View {
        TextInputActionButton(
            iconName: enabled ? "lock.fill" : "lock.open",
            foregroundStyle: enabled ? SharedStyle.Colors.Elements.active : SharedStyle.Colors.Elements.inactive,
            backgroundStyle: nil,
            action: onToggleEncryption
        )
        .disabled(!isEnabled)
        .accessibilityLabel(
            enabled
                ? String(localized: .omemoPolicyEncrypted)
                : String(localized: .omemoPolicyDisabledThis)
        )
        .contextMenu {
            Button(String(localized: "Chat.omemo.keys", defaultValue: "OMEMO keys…"), systemImage: "key") {
                onOpenSecurity()
            }
        }
    }

    func autofocusIfNeeded() {
        guard autofocusAllowed, isEnabled else { return }
        withTransaction(Transaction(animation: nil)) {
            isFocused = true
        }
    }

    /// The draft while composing, the edit's own words while editing.
    var textBinding: Binding<String> {
        Binding(
            get: { editingMessage != nil ? editText : text },
            set: { value in
                guard !isSending else { return }
                if editingMessage != nil {
                    editText = value
                } else {
                    text = value
                }
            }
        )
    }

    var trimmedText: String {
        (editingMessage != nil ? editText : text).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var hasContent: Bool {
        !trimmedText.isEmpty
    }

    /// A caption may be emptied: that removes it.
    var canSend: Bool {
        guard isEnabled, !isSending else { return false }
        if let editingMessage, editingMessage.isCaptioned {
            return trimmedText != editingMessage.body
        }
        return hasContent
    }

    var canOpenAttachmentPicker: Bool {
        editingMessage == nil
            && replyingToMessage == nil
            && !isSending
            && canAttach
            && isEnabled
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

    func sendMessage(silent: Bool = false) {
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
            } else {
                let sent = await onSend(message, replyingToMessage, silent)
                if sent, generation == composerGeneration, replyingToMessage != nil {
                    onCancelReplying()
                }
            }
            isSending = false
        }
    }

    func updateEditingState(previous: Int64?, current: Int64?) {
        switch (previous, current) {
        case (nil, .some), (.some, .some):
            editText = editingMessage?.body ?? ""
            isFocused = true

        case (.some, nil):
            editText = ""

        case (nil, nil):
            break
        }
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

/// NOTIFY.md §4: a blocked contact's composer is replaced by a line and an Unblock button.
struct ChatBlockedGate: View {
    let onUnblock: () -> Void

    var body: some View {
        HStack(spacing: SharedStyle.Spacing.medium) {
            Image(systemName: "hand.raised.fill")
                .foregroundStyle(SharedStyle.Colors.Text.sub)
            Text(String(localized: "Chat.Error.blocked"))
                .font(SharedStyle.Fonts.body2)
                .foregroundStyle(SharedStyle.Colors.Text.sub)
            Spacer()
            Button(String(localized: "ChatsList.actions.unblock", defaultValue: "Unblock contact"), action: onUnblock)
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
        }
        .padding(.horizontal, SharedStyle.Padding.medium)
        .padding(.vertical, SharedStyle.Padding.small)
        .materialBackground()
    }
}
