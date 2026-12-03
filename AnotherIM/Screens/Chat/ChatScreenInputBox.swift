import Combine
import SwiftUI
import UIKit

/// The composer: the text field over the chat's draft (a binding into the
/// view model, so a draft from another device can land in it), the
/// attachment menu, the reply banner, a forward waiting for a comment
/// (ChatForwardPicker.swift: Send sends the words, then the forward,
/// with nothing typed too), the edit mode (the OMEMO padlock is the
/// header's alone: the user, 2026-11-12, "omemo lock icon duplicated:
/// remove from input bar"), the tray of files waiting for Send
/// (ComposerTray.swift: a pick or a paste lands there, the words go as
/// their caption), the mic while there is nothing to send
/// (VoiceRecorder.swift), the sticker picker (StickerPickerView.swift),
/// and Send's menu: without sound, or scheduled (ScheduleMessageSheet.swift).
struct ChatScreenInputBox: View {
    @Environment(\.isWideWindow) private var isWideWindow
    /// Whether the composer has the keyboard, in either field.
    @Binding var isFocused: Bool
    /// The chat's draft (NOTIFY.md §3); edits go through the view model's `setDraftText`.
    @Binding var text: String
    let isEnabled: Bool
    let canAttach: Bool
    let allowsFileAttachments: Bool
    let autofocusAllowed: Bool
    /// The most files the tray holds.
    let attachmentLimit: Int
    /// The files picked or pasted, sent with the next Send.
    @ObservedObject var tray: ComposerTray
    let editingMessage: TackyMessage?
    let replyingToMessage: TackyMessage?
    /// The name the reply banner gives the quoted author ("You" for our own).
    let replyAuthorName: (TackyMessage) -> String
    let onCancelEditing: @MainActor () -> Void
    let onCancelReplying: @MainActor () -> Void
    let onPickerError: @MainActor (any Error) -> Void
    let onEdit: @MainActor (TackyMessage, String) async -> Bool
    /// The words, the reply, and whether it goes without sound.
    let onSend: @MainActor (String, TackyMessage?, Bool) async -> Bool
    /// The chat's scheduling, for Send's "Schedule message…"; `nil` leaves it out.
    var schedule: ChatSchedule?
    /// The words, the reply, when (microseconds), and whether it goes without sound.
    var onSchedule: (@MainActor (String, TackyMessage?, Int64, Bool) async -> Bool)?
    /// Hold-to-record; `nil` hides the mic.
    var voiceNotes: ComposerVoiceNotes?
    /// The sticker picker's packs and its send; `nil` hides its button.
    var stickers: ComposerStickers?
    /// Messages forwarded here, over the field until sent or dropped.
    var forwarding: ChatPendingForward?
    var onCancelForwarding: @MainActor () -> Void = {}
    /// files dropped on the field, sent where the chat sends files dropped on it
    var onDropFiles: (([NSItemProvider]) -> Void)?
    /// the sending account's picture inside the field; nil with one account
    var sendAsFace: ChatSendAsFace?

    @State private var editText = ""
    @State private var isSending = false
    @State private var composerGeneration: UInt64 = 0
    @State private var showsScheduleSheet = false
    @State private var showsStickers = false
    /// how far the words are scrolled under the sender's picture
    @State private var fieldScroll: CGFloat = 0
    /// The iPhone's SwiftUI field's focus, kept in step with `isFocused`.
    @FocusState private var textFieldFocused: Bool
    @StateObject private var recorder = VoiceRecorder()

    var body: some View {
        VStack(alignment: .leading, spacing: SharedStyle.Space.x4) {
            if let editingMessage {
                editingBanner(editingMessage)
            } else if let forwarding {
                ChatReplyPreview(
                    author: forwarding.author,
                    quotedBody: forwarding.body,
                    retracted: false,
                    attachments: forwarding.attachments,
                    leadingIcon: "arrowshape.turn.up.right",
                    accentColor: SharedStyle.Colors.Elements.active,
                    action: nil,
                    onClose: onCancelForwarding,
                    closeDisabled: isSending
                )
            } else if let replyingToMessage {
                ChatReplyPreview(
                    author: replyingToMessage.isOutgoing ? String(localized: .chatMessageYou) : replyAuthorName(replyingToMessage),
                    quotedBody: replyingToMessage.body,
                    retracted: replyingToMessage.retracted,
                    attachments: replyingToMessage.attachments,
                    leadingIcon: "arrowshape.turn.up.left",
                    accentColor: SharedStyle.Colors.Elements.active,
                    action: nil,
                    onClose: onCancelReplying,
                    closeDisabled: isSending
                )
            }
            ComposerLinkPreviewChip(isEditing: editingMessage != nil)
            // an edit sends no files: the tray waits, as the draft does, and is back once the edit ends
            if !tray.isEmpty, editingMessage == nil {
                ComposerTrayView(tray: tray)
            }
            if let notice = recorder.notice {
                Text(notice)
                    .font(SharedStyle.Fonts.caption)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                    .task(id: notice) {
                        try? await Task.sleep(for: .seconds(4))
                        if recorder.notice == notice { recorder.notice = nil }
                    }
            }
            inputRow
        }
        .contentShape(Rectangle())
        .sheet(isPresented: $showsScheduleSheet) {
            ScheduleMessageSheet(mode: .send, horizon: schedule?.horizon ?? 0) { at, silent in
                sendMessage(silent: silent, at: at)
            }
        }
        .onAppear(perform: connectRecorder)
        .onDisappear(perform: recorder.dismiss)
        .onReceive(callChanges) { recorder.callsChanged() }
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
    /// a reply's banner with a pencil: what is being edited, and the cross that leaves it
    func editingBanner(_ message: TackyMessage) -> some View {
        let title = message.isCaptioned
            ? String(localized: "Chat.message.editingCaption", defaultValue: "Editing the caption")
            : String(localized: .chatMessageEditing)
        return ChatReplyPreview(
            author: title,
            quotedBody: message.body,
            retracted: false,
            attachments: message.attachments,
            leadingIcon: "pencil",
            accentColor: SharedStyle.Colors.Elements.active,
            action: nil,
            onClose: onCancelEditing,
            closeDisabled: isSending,
            accessibilityText: title
        )
    }

    var inputRow: some View {
        HStack(alignment: .bottom, spacing: SharedStyle.Space.x6) {
            if recorder.isLocked {
                TextInputActionButton(
                    iconName: "trash",
                    foregroundStyle: SharedStyle.Colors.Avatar.crimsonInk,
                    backgroundStyle: SharedStyle.Colors.Avatar.crimsonFill.opacity(0.22),
                    action: recorder.cancel
                )
                .accessibilityLabel(String(localized: "Chat.voice.cancel", defaultValue: "Delete the voice message"))
            } else if recorder.isRecording {
                EmptyView()
            } else {
                ChatAttachMenu(
                    allowsFiles: allowsFileAttachments,
                    remaining: attachmentLimit - tray.items.count,
                    onPick: pasteAttachments,
                    onError: onPickerError
                ) {
                    TextInputActionGlyph(
                        // Telegram for macOS's paperclip in the wide window.
                        iconName: isWideWindow ? "paperclip" : "plus",
                        foregroundStyle: canOpenAttachmentPicker
                            ? SharedStyle.Colors.Elements.active
                            : SharedStyle.Colors.Elements.inactive
                    )
                }
                .disabled(!canOpenAttachmentPicker)
                .accessibilityLabel(String(localized: "Chat.Attachments.attach", defaultValue: "Attach"))
            }

            textField
            .padding(.horizontal, SharedStyle.Space.x12)
            .padding(.vertical, SharedStyle.Composer.fieldPadding)
            .padding(.top, faceLift)
            .disabled(!isEnabled)
            .overlay { senderFace }
            .materialBackground()
            .opacity(recorder.isRecording ? 0 : (isEnabled ? 1 : 0.45))
            .overlay {
                if recorder.isRecording {
                    VoiceRecordingBar(recorder: recorder)
                }
            }

            if let stickers, editingMessage == nil, !recorder.isRecording {
                stickerButton(stickers)
            }

            if showsMic {
                VoiceRecordButton(recorder: recorder, isEnabled: isEnabled)
            } else {
                sendButton
            }
        }
    }

    /// The words' field: SwiftUI's on the iPhone, where Return on the
    /// on-screen keyboard breaks the line; elsewhere (the Mac, an iPad)
    /// ChatComposerField, whose Return sends, Shift- or Option-Return
    /// breaking the line as in anotherim-js, and whose Cmd-V or Ctrl-V of
    /// a picture or a file attaches it.
    @ViewBuilder
    var textField: some View {
        // the first line alone gives way to the sender's picture, which SwiftUI's field cannot do
        if Self.usesKeyboardField || sendAsFace != nil {
            keyboardField
        } else {
            TextField(
                "",
                text: textBinding,
                prompt: Text(String(localized: .chatTextfieldPrompt))
                    .foregroundStyle(SharedStyle.Colors.Text.placeholder),
                axis: .vertical
            )
            .textFieldStyle(.plain)
            .font(SharedStyle.Fonts.composer)
            .foregroundStyle(SharedStyle.Colors.Text.main)
            .tint(SharedStyle.Colors.Shape.black)
            .focused($textFieldFocused)
            .lineLimit(1 ... 10)
            .onAppear { textFieldFocused = isFocused }
            .onChange(of: isFocused) { _, focused in
                if textFieldFocused != focused { textFieldFocused = focused }
            }
            .onChange(of: textFieldFocused) { _, focused in
                if isFocused != focused { isFocused = focused }
            }
        }
    }

    /// Everywhere but the iPhone: a Mac, and an iPad, which a keyboard
    /// case or a Magic Keyboard usually types on.
    static var usesKeyboardField: Bool {
        UIDevice.current.userInterfaceIdiom != .phone
    }

    /// ChatComposerField with the prompt over it while empty.
    var keyboardField: some View {
        let isEmpty = (editingMessage != nil ? editText : text).isEmpty
        return ChatComposerField(
            text: textBinding,
            isFocused: $isFocused,
            isEnabled: isEnabled,
            onSubmit: { sendMessage() },
            onPasteAttachments: canOpenAttachmentPicker ? { pasteAttachments($0) } : nil,
            onDropFiles: canOpenAttachmentPicker ? onDropFiles : nil,
            firstLineIndent: faceIndent,
            onScroll: sendAsFace == nil ? nil : { if fieldScroll != $0 { fieldScroll = $0 } }
        )
        .overlay(alignment: .topLeading) {
            if isEmpty {
                Text(String(localized: .chatTextfieldPrompt))
                    .font(SharedStyle.Fonts.composer)
                    .foregroundStyle(SharedStyle.Colors.Text.placeholder)
                    .lineLimit(1)
                    .padding(.leading, faceIndent)
                    .allowsHitTesting(false)
            }
        }
    }

    /// the sender's picture standing on the first line's baseline as a capital does, clear of the line under it,
    /// going up with the words when they scroll
    @ViewBuilder
    var senderFace: some View {
        if let sendAsFace {
            sendAsFace
                .padding(.leading, SharedStyle.Composer.faceInset)
                .padding(.top, SharedStyle.Composer.fieldPadding + faceLift + faceRise)
                .offset(y: -fieldScroll)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .clipped()
        }
    }

    static var faceSide: CGFloat {
        SharedStyle.Fonts.element(SharedListRowIconSize.extraSmall.size)
    }

    /// the picture's top from the first line's: above it where the picture is taller than the letters
    var faceRise: CGFloat {
        ChatComposerField.font.ascender - Self.faceSide
    }

    /// the words moved down for a picture that would stand out of the field
    var faceLift: CGFloat {
        sendAsFace == nil ? 0 : max(0, SharedStyle.Space.x2 - SharedStyle.Composer.fieldPadding - faceRise)
    }

    /// the first line's start past the picture, measured from the words' own edge
    var faceIndent: CGFloat {
        sendAsFace == nil ? 0 : Self.faceSide + 2 * SharedStyle.Composer.faceInset - SharedStyle.Space.x12
    }

    /// A pasted picture or file goes into the tray as a picked one does;
    /// the field keeps the keys, for the caption.
    func pasteAttachments(_ attachments: [PickedAttachment]) {
        tray.add(attachments, allowsFiles: allowsFileAttachments, limit: attachmentLimit)
    }

    var sendButton: some View {
        TextInputActionButton(
            iconName: editingMessage != nil
                ? "checkmark"
                : (hasContent || forwarding != nil || !tray.isEmpty ? "paperplane.fill" : "paperplane"),
            foregroundStyle: editingMessage != nil
                ? .white
                : (canSend ? SharedStyle.Colors.Elements.active : SharedStyle.Colors.Elements.inactive),
            backgroundStyle: nil,
            prominentFill: editingMessage == nil ? nil : (canSend ? SharedStyle.Colors.Elements.activeFill : SharedStyle.Colors.Elements.inactive),
            action: { sendMessage() }
        )
        .disabled(!canSend)
        .accessibilityLabel(editingMessage != nil ? String(localized: .globalSave) : String(localized: "Chat.input.send", defaultValue: "Send"))
        .contextMenu {
            // A long press: the same words, with no sound at the other end
            // (https://ns.another.im/silent/0). Not with files queued: a file goes with
            // a sound and now (AttachmentService).
            if editingMessage == nil, canSend, tray.isEmpty {
                Button(
                    String(localized: "Chat.send.silent", defaultValue: "Send without sound"),
                    systemImage: "bell.slash"
                ) {
                    sendMessage(silent: true)
                }
                if let schedule, onSchedule != nil, forwarding == nil {
                    ScheduleSendMenuItem(schedule: schedule) {
                        showsScheduleSheet = true
                    }
                }
            }
        }
    }

    /// anotherim-js's sticker button, right of the field (composer.ts): the
    /// picker as a popover over it in the wide window, a sheet with detents
    /// on the phone (a popover in a compact width becomes one).
    func stickerButton(_ stickers: ComposerStickers) -> some View {
        TextInputActionButton(
            iconName: "face.smiling",
            foregroundStyle: isEnabled ? SharedStyle.Colors.Elements.active : SharedStyle.Colors.Elements.inactive,
            backgroundStyle: nil,
            action: { showsStickers = true }
        )
        .disabled(!isEnabled)
        .accessibilityLabel(String(localized: "Stickers.title", defaultValue: "Stickers"))
        .popover(isPresented: $showsStickers, arrowEdge: .bottom) {
            StickerPickerView(library: stickers.library) { item in
                // The reply waiting over the field goes with the sticker,
                // and its banner once the sticker went, as Send takes it.
                let reply = replyingToMessage
                Task { @MainActor in
                    let generation = composerGeneration
                    let sent = await stickers.send(item, reply)
                    if sent, reply != nil, generation == composerGeneration {
                        onCancelReplying()
                    }
                }
            }
            .frame(
                minWidth: isWideWindow ? 360 : nil,
                idealWidth: isWideWindow ? 400 : nil,
                minHeight: isWideWindow ? 420 : nil,
                idealHeight: isWideWindow ? 480 : nil
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
    }

    /// The mic in Send's place: nothing to send, nothing being edited or
    /// answered (a voice note carries no reply), and a note under way stays.
    var showsMic: Bool {
        guard voiceNotes != nil else { return false }
        if recorder.isRecording { return true }
        return editingMessage == nil && replyingToMessage == nil && forwarding == nil && !hasContent && tray.isEmpty && canAttach && !isSending
    }

    /// Read on the next turn, once the change is made (`objectWillChange`
    /// fires before it); the main queue, not the run loop, so a held
    /// finger (the run loop tracking it) does not hold it back.
    var callChanges: AnyPublisher<Void, Never> {
        (voiceNotes?.callChanges?.eraseToAnyPublisher() ?? Empty().eraseToAnyPublisher())
            .receive(on: DispatchQueue.main)
            .eraseToAnyPublisher()
    }

    func connectRecorder() {
        guard let voiceNotes else { return }
        recorder.isInCall = voiceNotes.isInCall
        recorder.onRecorded = { url, milliseconds in
            Task { @MainActor in
                await voiceNotes.send(url, milliseconds)
            }
        }
    }

    func autofocusIfNeeded() {
        guard autofocusAllowed || forwarding != nil, isEnabled else { return }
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

    /// A caption may be emptied: that removes it. Files in the tray send
    /// with an empty field, but never with an edit (ComposerTray.canSend).
    var canSend: Bool {
        guard isEnabled, !isSending else { return false }
        if let editingMessage, editingMessage.isCaptioned {
            return trimmedText != editingMessage.body
        }
        let editing = editingMessage != nil
        return ComposerTray.canSend(words: trimmedText, trayCount: tray.items.count, editing: editing) || (!editing && forwarding != nil)
    }

    var canOpenAttachmentPicker: Bool {
        editingMessage == nil
            && forwarding == nil
            && !isSending
            && canAttach
            && isEnabled
            && tray.items.count < attachmentLimit
    }

    func sendMessage(silent: Bool = false, at: Int64? = nil) {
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
                let sent = if let at, let onSchedule {
                    await onSchedule(message, replyingToMessage, at, silent)
                } else {
                    await onSend(message, replyingToMessage, silent)
                }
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
    /// the edit's apply: filled with the accent, as hig's prominent button and telegram's apply
    var prominentFill: Color?
    let action: () -> Void

    var body: some View {
        let button = Button(action: action) {
            Image(systemName: iconName)
                .font(SharedStyle.Fonts.glyph.weight(prominentFill == nil ? .regular : .semibold))
                .foregroundStyle(foregroundStyle)
                .symbolRenderingMode(.monochrome)
                .composerGlyphFrame()
                .contentShape(Rectangle())
        }
        .padding(SharedStyle.Composer.buttonPadding)
        if let prominentFill {
            button.background(prominentFill, in: RoundedRectangle(cornerRadius: SharedStyle.CornerRadius.medium, style: .continuous))
        } else {
            button
                .background(
                    backgroundStyle ?? .clear,
                    in: RoundedRectangle(cornerRadius: SharedStyle.CornerRadius.medium)
                )
                .materialBackground()
        }
    }
}

/// a plain composer button's look, for a menu's label
private struct TextInputActionGlyph: View {
    let iconName: String
    let foregroundStyle: Color

    var body: some View {
        Image(systemName: iconName)
            .font(SharedStyle.Fonts.glyph)
            .foregroundStyle(foregroundStyle)
            .symbolRenderingMode(.monochrome)
            .composerGlyphFrame()
            .padding(SharedStyle.Composer.buttonPadding)
            .contentShape(Rectangle())
            .materialBackground()
    }
}

/// What the composer's sticker button needs: the account's packs, and the
/// send of one to the open chat, as a reply to the row given (the banner's),
/// answering whether it went.
struct ComposerStickers {
    let library: StickerLibrary
    let send: @MainActor (PackSticker, TackyMessage?) async -> Bool
}

/// NOTIFY.md §4: a blocked contact's composer is replaced by a line and an Unblock button.
struct ChatBlockedGate: View {
    let onUnblock: () -> Void

    var body: some View {
        HStack(spacing: SharedStyle.Space.x6) {
            Image(systemName: "hand.raised.fill")
                .foregroundStyle(SharedStyle.Colors.Text.sub)
            Text(String(localized: "Chat.Error.blocked"))
                .font(SharedStyle.Fonts.callout)
                .foregroundStyle(SharedStyle.Colors.Text.sub)
            Spacer()
            Button(String(localized: "ChatsList.actions.unblock", defaultValue: "Unblock contact"), action: onUnblock)
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
        }
        .padding(.horizontal, SharedStyle.Space.x12)
        .padding(.vertical, SharedStyle.Space.x8)
        .materialBackground()
    }
}
