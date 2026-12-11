import Combine
import SwiftUI
import UIKit

/// What the composer's buttons need from the chat beside the words: the voice notes and the stickers.
struct ComposerVoiceNotesAndStickers {
    var voiceNotes: ComposerVoiceNotes?
    var stickers: ComposerStickers?
}

/// The account's sticker packs and the send of one to the open chat, as a reply to the row given.
struct ComposerStickers {
    let library: StickerLibrary
    let send: @MainActor (PackSticker, TackyMessage?) async -> Bool
}

/// The composer: the banner (a reply, a forward, an edit), the link preview, the tray of files, and the row in
/// columns (style guide 4в6): the paperclip, the one field with the stickers' face in it, Send (or the mic, or
/// the edit's filled tick). The banner stands on the same columns: its glyph over the paperclip, its quote
/// over the field, its cross over Send. Every height follows the text.
struct ChatComposer: View {
    @Binding var isFocused: Bool
    /// the chat's draft; an edit's words are the composer's own
    @Binding var text: String
    let isEnabled: Bool
    let canAttach: Bool
    let allowsFileAttachments: Bool
    let takesKeysOnEntry: Bool
    let attachmentLimit: Int
    @ObservedObject var tray: ComposerTray
    let editingMessage: TackyMessage?
    let replyingToMessage: TackyMessage?
    let replyAuthorName: (TackyMessage) -> String
    var forwarding: ChatPendingForward?
    let onCancelBanner: @MainActor () -> Void
    let onPickerError: @MainActor (any Error) -> Void
    let onEdit: @MainActor (TackyMessage, String) async -> Bool
    /// the words, the reply, and whether it goes without sound
    let onSend: @MainActor (String, TackyMessage?, Bool) async -> Bool
    var schedule: ChatSchedule?
    var onSchedule: (@MainActor (String, TackyMessage?, Int64, Bool) async -> Bool)?
    var extras = ComposerVoiceNotesAndStickers()
    /// the sending account's picture at the field's start, while another account holds the chat (style guide 4в32)
    var accountFace: AnyView?
    /// files dropped on the field, sent where the chat sends files dropped on it
    var onDropFiles: (([NSItemProvider]) -> Void)?

    @State private var editText = ""
    @State private var isSending = false
    @State private var generation: UInt64 = 0
    @State private var showsSchedule = false
    @State private var showsStickers = false
    @StateObject private var recorder = VoiceRecorder()
    @Environment(\.isWideWindow) private var isWideWindow
    @Environment(\.composerLinkPreviews) private var linkPreviews
    @ScaledMetric(relativeTo: .body) private var column = SharedStyle.Size.hitTarget

    var body: some View {
        VStack(alignment: .leading, spacing: SharedStyle.Space.x6) {
            banner
            if let linkPreviews, editingMessage == nil {
                ChatComposerLinkPreview(model: linkPreviews, column: column)
            }
            // an edit sends no files: the tray waits, as the draft does, and is back once the edit ends
            if !tray.isEmpty, editingMessage == nil {
                ChatComposerTray(tray: tray)
                    .padding(.leading, column + SharedStyle.Space.x6)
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
            row
        }
        .sheet(isPresented: $showsSchedule) {
            ChatScheduleSheet(mode: .send, horizon: schedule?.horizon ?? 0) { at, silent in
                send(silent: silent, at: at)
            }
        }
        .onAppear(perform: connectRecorder)
        .onDisappear(perform: recorder.dismiss)
        .onReceive(callChanges) { recorder.callsChanged() }
        .onChange(of: editingMessage?.timestamp) { previous, current in
            generation &+= 1
            switch (previous, current) {
            case (_, .some):
                editText = editingMessage?.body ?? ""
                isFocused = true

            case (.some, nil):
                editText = ""

            case (nil, nil):
                break
            }
        }
        .onChange(of: replyingToMessage?.timestamp) { _, current in
            generation &+= 1
            if current != nil { isFocused = true }
        }
        .onChange(of: isEnabled) { _, enabled in
            if !enabled { isFocused = false }
        }
    }
}

// MARK: - Banner

private extension ChatComposer {
    @ViewBuilder
    var banner: some View {
        if let editingMessage {
            bannerRow(glyph: "pencil") {
                ChatQuote(
                    author: editingMessage.isCaptioned
                        ? String(localized: "Chat.message.editingCaption", defaultValue: "Editing the caption")
                        : String(localized: .chatMessageEditing),
                    text: editingMessage.body,
                    attachments: editingMessage.attachments,
                    tint: SharedStyle.Colors.Elements.active,
                    lineLimit: 1
                )
            }
        } else if let forwarding {
            bannerRow(glyph: "arrowshape.turn.up.right") {
                ChatQuote(author: forwarding.author, text: forwarding.body, attachments: forwarding.attachments, tint: SharedStyle.Colors.Elements.active, lineLimit: 1)
            }
        } else if let replyingToMessage {
            bannerRow(glyph: "arrowshape.turn.up.left") {
                ChatQuote(
                    author: replyingToMessage.isOutgoing ? String(localized: .chatMessageYou) : replyAuthorName(replyingToMessage),
                    text: replyingToMessage.body,
                    isRetracted: replyingToMessage.retracted,
                    attachments: replyingToMessage.attachments,
                    tint: SharedStyle.Colors.Elements.active,
                    lineLimit: 1
                )
            }
        }
    }

    func bannerRow(glyph: String, @ViewBuilder quote: () -> some View) -> some View {
        HStack(spacing: SharedStyle.Space.x6) {
            Image(systemName: glyph)
                .font(SharedStyle.Fonts.body)
                .foregroundStyle(SharedStyle.Colors.Elements.active)
                .frame(width: column)
                .accessibilityHidden(true)
            quote()
            Button(action: onCancelBanner) {
                Image(systemName: "xmark")
                    .font(SharedStyle.Fonts.body.weight(.semibold))
                    .foregroundStyle(SharedStyle.Colors.Elements.active)
                    .frame(width: column, height: column)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isSending)
            .accessibilityLabel(String(localized: .globalCancel))
            .accessibilityIdentifier("chat.composer.banner.cancel")
        }
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}

// MARK: - The row

private extension ChatComposer {
    var row: some View {
        HStack(alignment: .bottom, spacing: SharedStyle.Space.x6) {
            leadingButton
            field
                .opacity(recorder.isRecording ? 0 : 1)
                .overlay {
                    if recorder.isRecording {
                        ChatVoiceBar(recorder: recorder)
                    }
                }
            if showsMic {
                ChatVoiceButton(recorder: recorder, isEnabled: isEnabled, column: column)
            } else {
                sendButton
            }
        }
    }

    /// the paperclip, always there; off while editing or forwarding; the bin while a locked note records
    @ViewBuilder
    var leadingButton: some View {
        if recorder.isLocked {
            glyphButton("trash", tint: SharedStyle.Colors.Status.red, label: String(localized: "Chat.voice.cancel", defaultValue: "Delete the voice message"), action: recorder.cancel)
        } else {
            ChatAttachMenu(
                allowsFiles: allowsFileAttachments,
                remaining: attachmentLimit - tray.items.count,
                onPick: { tray.add($0, allowsFiles: allowsFileAttachments, limit: attachmentLimit) },
                onError: onPickerError,
                face: {
                    Image(systemName: "paperclip")
                        .font(SharedStyle.Fonts.glyph)
                        .foregroundStyle(SharedStyle.Colors.Elements.active)
                        .frame(width: column, height: column)
                        .contentShape(Rectangle())
                }
            )
            .accessibilityLabel(String(localized: "Chat.Attachments.attach", defaultValue: "Attach"))
            .disabled(!canOpenPicker)
            .opacity(canOpenPicker ? 1 : SharedStyle.Dim.muted)
            .accessibilityIdentifier("chat.composer.attach")
        }
    }

    /// the picture 24 grown with the text, 6 from the field's edge and 6 before the words
    private var faceSide: CGFloat {
        SharedStyle.Fonts.element(SharedListRowIconSize.extraSmall.size)
    }

    private var faceIndent: CGFloat {
        accountFace == nil ? 0 : faceSide + 2 * SharedStyle.Space.x6 - SharedStyle.Space.x12
    }

    var field: some View {
        HStack(alignment: .bottom, spacing: 0) {
            ChatComposerField(
                text: words,
                isFocused: $isFocused,
                isEnabled: isEnabled,
                takesKeysOnEntry: takesKeysOnEntry,
                firstLineIndent: faceIndent,
                onSubmit: { send() },
                onPasteAttachments: canOpenPicker ? { tray.add($0, allowsFiles: allowsFileAttachments, limit: attachmentLimit) } : nil,
                onDropFiles: canOpenPicker ? onDropFiles : nil
            )
            .overlay(alignment: .topLeading) {
                if (editingMessage != nil ? editText : text).isEmpty {
                    Text(String(localized: .chatTextfieldPrompt))
                        .font(SharedStyle.Fonts.composer)
                        .foregroundStyle(SharedStyle.Colors.Text.placeholder)
                        .lineLimit(1)
                        .padding(.leading, faceIndent)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .padding(.vertical, SharedStyle.Composer.fieldPadding)
            .padding(.leading, SharedStyle.Space.x12)
            .overlay(alignment: .topLeading) {
                if let accountFace {
                    accountFace
                        .frame(width: faceSide, height: faceSide)
                        .padding(.leading, SharedStyle.Space.x6)
                        .padding(.top, max(SharedStyle.Space.x2, SharedStyle.Composer.fieldPadding + (ChatComposerField.font.lineHeight - faceSide) / 2))
                }
            }
            .padding(.trailing, extras.stickers == nil || editingMessage != nil ? SharedStyle.Space.x12 : 0)
            if let stickers = extras.stickers, editingMessage == nil {
                stickerButton(stickers)
            }
        }
        .frame(minHeight: column)
        .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: SharedStyle.Radius.field, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: SharedStyle.Radius.field, style: .continuous)
                .strokeBorder(SharedStyle.Colors.Shape.separator, lineWidth: SharedStyle.Size.hairline)
        }
        .opacity(isEnabled ? 1 : SharedStyle.Dim.muted)
    }

    /// Send; while editing the filled tick, its neighbours' shape and size; a long press sends without sound or
    /// schedules
    var sendButton: some View {
        Button { send() } label: {
            Group {
                if editingMessage != nil {
                    // an edit waits up to ten seconds for the peer's keys; refused, it stays open with its words
                    Group {
                        if isSending {
                            ProgressView()
                                .tint(.white)
                        } else {
                            Image(systemName: "checkmark")
                                .font(SharedStyle.Fonts.body.weight(.bold))
                                .foregroundStyle(.white)
                        }
                    }
                    .frame(width: column - SharedStyle.Space.x8, height: column - SharedStyle.Space.x8)
                    .background(SharedStyle.Colors.Elements.activeFill, in: Circle())
                } else {
                    Image(systemName: hasWords || forwarding != nil || !tray.isEmpty ? "paperplane.fill" : "paperplane")
                        .font(SharedStyle.Fonts.glyph)
                        .foregroundStyle(SharedStyle.Colors.Elements.active)
                }
            }
            .frame(width: column, height: column)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!canSend)
        .opacity(canSend ? 1 : SharedStyle.Dim.muted)
        .accessibilityLabel(editingMessage != nil ? String(localized: .globalSave) : String(localized: "Chat.input.send", defaultValue: "Send"))
        .accessibilityIdentifier("chat.composer.send")
        .kitHoldMenu {
            guard editingMessage == nil, canSend, tray.isEmpty else { return [] }
            var entries: [KitMenuEntry] = [
                .item(KitMenuItem(id: "send.silent", title: String(localized: "Chat.send.silent", defaultValue: "Send without sound"), systemImage: "bell.slash") {
                    send(silent: true)
                })
            ]
            if let schedule, onSchedule != nil, forwarding == nil {
                entries.append(ScheduleSendMenuItem.entry(schedule) { showsSchedule = true })
            }
            return entries
        }
    }

    /// the stickers' face inside the field's trailing edge: a popover in the wide window, a sheet on a phone
    func stickerButton(_ stickers: ComposerStickers) -> some View {
        Button { showsStickers = true } label: {
            Image(systemName: "face.smiling")
                .font(SharedStyle.Fonts.glyph)
                .foregroundStyle(SharedStyle.Colors.Text.sub)
                .frame(width: column, height: column)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled || recorder.isRecording)
        .accessibilityLabel(String(localized: "Stickers.title", defaultValue: "Stickers"))
        .popover(isPresented: $showsStickers, arrowEdge: .bottom) {
            StickerPicker(library: stickers.library) { item in
                // the reply over the field goes with the sticker
                let reply = replyingToMessage
                Task { @MainActor in
                    let started = generation
                    let sent = await stickers.send(item, reply)
                    if sent, reply != nil, started == generation { onCancelBanner() }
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

    func glyphButton(_ name: String, tint: Color, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name)
                .font(SharedStyle.Fonts.glyph)
                .foregroundStyle(tint)
                .frame(width: column, height: column)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

// MARK: - Sending

private extension ChatComposer {
    var words: Binding<String> {
        Binding(
            get: { editingMessage != nil ? editText : text },
            set: { value in
                if editingMessage != nil { editText = value } else { text = value }
            }
        )
    }

    var trimmed: String {
        (editingMessage != nil ? editText : text).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var hasWords: Bool { !trimmed.isEmpty }

    /// a caption may be emptied, which removes it; files send with an empty field, never with an edit
    var canSend: Bool {
        guard isEnabled, !isSending else { return false }
        if let editingMessage, editingMessage.isCaptioned { return trimmed != editingMessage.body }
        let editing = editingMessage != nil
        return ComposerTray.canSend(words: trimmed, trayCount: tray.items.count, editing: editing) || (!editing && forwarding != nil)
    }

    /// the mic in Send's place: nothing to send, edit, answer or forward; a note under way stays
    var showsMic: Bool {
        guard extras.voiceNotes != nil else { return false }
        if recorder.isRecording { return true }
        return editingMessage == nil && replyingToMessage == nil && forwarding == nil && !hasWords && tray.isEmpty && canAttach && !isSending
    }

    /// files may go as a reply, the words their caption (style guide 4в6)
    var canOpenPicker: Bool {
        editingMessage == nil && forwarding == nil && !isSending && canAttach && isEnabled && tray.items.count < attachmentLimit
    }

    var callChanges: AnyPublisher<Void, Never> {
        (extras.voiceNotes?.callChanges?.eraseToAnyPublisher() ?? Empty().eraseToAnyPublisher())
            .receive(on: DispatchQueue.main)
            .eraseToAnyPublisher()
    }

    func connectRecorder() {
        guard let voiceNotes = extras.voiceNotes else { return }
        recorder.isInCall = voiceNotes.isInCall
        recorder.onRecorded = { url, milliseconds in
            Task { @MainActor in await voiceNotes.send(url, milliseconds) }
        }
    }

    func send(silent: Bool = false, at: Int64? = nil) {
        guard canSend else { return }
        let words = trimmed
        isSending = true
        Task { @MainActor in
            let started = generation
            if let editingMessage {
                // words typed while it saved keep the edit open with them
                if await onEdit(editingMessage, words), started == generation, trimmed == words { onCancelBanner() }
            } else {
                let sent = if let at, let onSchedule {
                    await onSchedule(words, replyingToMessage, at, silent)
                } else {
                    await onSend(words, replyingToMessage, silent)
                }
                if sent, started == generation, replyingToMessage != nil { onCancelBanner() }
            }
            isSending = false
        }
    }
}
