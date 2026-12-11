import SwiftUI

/// The composer, or what stands in its place: selection's acts, a gate. On one bar down to the screen's edge,
/// with the keyboard's room under it while an opening chat waits for the keyboard (ChatOpeningKeyboard).
extension ChatScreen {
    var composerArea: some View {
        VStack(spacing: 0) {
            composerContent
                .padding(.horizontal, SharedStyle.Space.x8)
                .padding(.vertical, isSearching ? 0 : SharedStyle.Composer.barPadding)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { composerHeight = $0 }
            Color.clear
                .frame(height: openingKeyboard.reserve)
        }
        .background {
            Rectangle()
                .fill(.bar)
                .overlay(alignment: .top) { KitBarRule() }
                .ignoresSafeArea(edges: .bottom)
        }
        .animation(SharedStyle.Motion.bar, value: editingMessage?.timestamp)
        .animation(SharedStyle.Motion.bar, value: replyingToMessage?.timestamp)
        // a pull down that starts on the composer puts the keyboard away too, the whole of it (style guide 4в1)
        .simultaneousGesture(
            DragGesture(minimumDistance: SharedStyle.Space.x12)
                .onEnded { drag in
                    guard isInputFocused, drag.translation.height > abs(drag.translation.width),
                          drag.predictedEndTranslation.height > composerHeight
                    else { return }
                    isInputFocused = false
                }
        )
    }

    @ViewBuilder
    private var composerContent: some View {
        if isSelecting {
            selectionBar
        } else if isSearching {
            ChatSearchPanel(search: viewModel.search)
        } else if viewModel.isBlocked {
            ChatBlockedGate { Task { await viewModel.unblock() } }
        } else if presenceGate != .open {
            ChatPresenceGate(
                state: presenceGate,
                name: viewModel.title,
                onAsk: { Task { try? await env.api().rosterAdd(viewModel.owner.rawValue, jid: viewModel.peer.rawValue) } },
                onReport: gateReport
            )
        } else if let room = viewModel.room, let gate = room.gate {
            ChatRoomGate(
                gate: gate,
                onPrimary: { openGate(gate, room: room) },
                onChangeNick: { askNick(room) },
                onRemove: { Task { await room.removeDestroyed() } },
                onAltRoom: { openAltRoom(room) }
            )
        } else {
            VStack(spacing: SharedStyle.Space.x4) {
                ChatScheduledPill(schedule: viewModel.schedule, action: showScheduledMessages)
                if !viewModel.pendingUploads.isEmpty {
                    ChatPendingUploads(
                        uploads: viewModel.pendingUploads,
                        onRetry: { upload in Task { await viewModel.retryUpload(upload) } },
                        onDismiss: { upload in Task { await viewModel.dismissUpload(upload) } }
                    )
                }
                composer
            }
        }
    }

    /// the composer, with the sending account's picture while another account holds the chat
    private var composer: some View {
        ChatSendAsReader(sendAs: viewModel.sendAs) { others in
            composer(accountFace: others.isEmpty ? nil : AnyView(ChatSendAsFace(sendAs: viewModel.sendAs, avatars: env.avatars, onPick: openOnAccount)))
        }
    }

    /// the same chat on another account, in this one's place
    func openOnAccount(_ account: BareJID) {
        let peer = viewModel.peer
        let name = viewModel.title
        let isRoom = viewModel.isGroupChat
        let model = { ChatViewModel(appEnv: env, owner: account, peer: peer, displayName: name, isRoom: isRoom) }
        if chatPane == nil, let replaceChat {
            // the keys go back first: held by the leaving field, they never reached the one taking its place
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            replaceChat.replace(with: model())
        } else {
            router.showChat(in: chatPane, model())
        }
    }

    private func composer(accountFace: AnyView?) -> some View {
        ChatComposer(
            isFocused: $isInputFocused,
            text: draftBinding,
            isEnabled: viewModel.canSend,
            canAttach: viewModel.canAttach,
            allowsFileAttachments: env.attachmentSettings.accessFromFiles,
            takesKeysOnEntry: takesKeysOnEntry,
            attachmentLimit: Self.attachmentLimit,
            tray: viewModel.tray,
            editingMessage: editingMessage,
            replyingToMessage: replyingToMessage,
            replyAuthorName: { message in
                viewModel.isGroupChat && !message.nick.isEmpty ? message.nick : viewModel.title
            },
            forwarding: viewModel.pendingForward,
            onCancelBanner: cancelBanner,
            onPickerError: viewModel.reportAttachmentPickerError,
            onEdit: viewModel.edit,
            onSend: { text, replyTo, silent in
                if viewModel.pendingForward != nil {
                    return await viewModel.sendPendingForward(comment: text, silent: silent)
                }
                if !viewModel.tray.isEmpty {
                    return await viewModel.sendTray(text, replyTo: replyTo)
                }
                return await viewModel.sendMessage(text, replyTo: replyTo, silent: silent)
            },
            schedule: viewModel.schedule,
            onSchedule: { text, replyTo, at, silent in
                await viewModel.sendMessage(text, replyTo: replyTo, silent: silent, at: at)
            },
            extras: ComposerVoiceNotesAndStickers(
                voiceNotes: ComposerVoiceNotes(
                    isInCall: { env.calls?.hasLiveCall ?? false },
                    callChanges: env.calls?.objectWillChange,
                    send: { url, milliseconds in
                        await viewModel.sendVoiceNote(fileURL: url, durationMilliseconds: milliseconds)
                    }
                ),
                stickers: ComposerStickers(library: viewModel.stickerLibrary, send: viewModel.sendSticker)
            ),
            accountFace: accountFace,
            onDropFiles: takeDropped
        )
        .environment(\.composerLinkPreviews, viewModel.linkPreviews)
    }

    /// where the composer would take a picked or a pasted file
    var takesDroppedFiles: Bool {
        !isSelecting && !isSearching && !viewModel.isBlocked && presenceGate == .open && viewModel.room?.gate == nil
            && editingMessage == nil && viewModel.pendingForward == nil && viewModel.canSend && viewModel.canAttach
    }

    func takeDropped(_ providers: [NSItemProvider]) {
        let allowsFiles = env.attachmentSettings.accessFromFiles
        Task { await viewModel.takeDropped(providers, allowsFiles: allowsFiles, limit: Self.attachmentLimit) }
    }

    /// the chat takes the keys as it opens (Settings' autofocus), or a forward waits for its words
    var takesKeysOnEntry: Bool {
        env.interfaceSettings.chatAutofocus || viewModel.pendingForward != nil
    }

    /// the banner's cross: the edit, else the forward, else the reply
    func cancelBanner() {
        if editingMessage != nil {
            editingMessage = nil
        } else if viewModel.pendingForward != nil {
            viewModel.pendingForward = nil
        } else {
            replyingToMessage = nil
        }
    }

    /// `@…` suggestions floating over the composer
    @ViewBuilder
    var mentionSuggestions: some View {
        if let room = viewModel.room, room.gate == nil, let query = RoomMentions.activeQuery(in: viewModel.draftText) {
            let candidates = RoomMentions.suggestions(for: query.text, candidates: room.mentionCandidates, excluding: room.state.me.nick, limit: 6)
            let everyone = RoomMentions.everyoneMatches(query.text, label: ChatMentionSuggestions.everyoneLabel)
            if !candidates.isEmpty || everyone {
                ChatMentionSuggestions(candidates: candidates, offersEveryone: everyone, colorOf: room.authors.color(forNick:)) { nick in
                    viewModel.pickMention(nick, for: query)
                }
                .padding(.horizontal, SharedStyle.Space.x16)
                .padding(.bottom, composerHeight + SharedStyle.Space.x8)
                .transition(.opacity)
            }
        }
    }

    var selectionBar: some View {
        let picked = viewModel.selection.messages(in: viewModel.messages)
        let actions = ChatSelectionActions(
            picked,
            canReply: viewModel.canReply,
            canForward: viewModel.canForward,
            canDeleteForMe: viewModel.canDeleteForMe,
            canRetract: viewModel.canRetract,
            canRetry: viewModel.canRetry
        )
        return ChatSelectionBar(
            actions: actions,
            onReply: {
                guard let message = picked.first else { return }
                viewModel.selection.clear()
                reply(message)
            },
            onForward: {
                viewModel.selection.clear()
                showForward(picked)
            },
            onCopy: { viewModel.selection.copy(picked) },
            onDelete: { confirmDelete(picked) },
            onRetry: {
                viewModel.selection.clear()
                picked.first.map(viewModel.retry)
            }
        )
    }
}

/// Reads the other accounts that hold the chat, observed on their own, for the composer's picture.
private struct ChatSendAsReader<Content: View>: View {
    @ObservedObject var sendAs: ChatSendAs
    @ViewBuilder let content: ([BareJID]) -> Content

    var body: some View {
        content(sendAs.others)
    }
}
