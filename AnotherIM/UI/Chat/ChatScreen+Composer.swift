import SwiftUI

/// The composer, or what stands in its place.
extension ChatScreen {
    @ViewBuilder
    var composerArea: some View {
        Group {
            if isSelecting {
                selectionBar
            } else if viewModel.isBlocked {
                ChatBlockedGate {
                    Task { await viewModel.unblock() }
                }
            } else if presenceGate != .open {
                ChatPresenceGate(
                    state: presenceGate,
                    name: viewModel.title,
                    onAsk: {
                        Task { try? await env.api().rosterAdd(viewModel.owner.rawValue, jid: viewModel.peer.rawValue) }
                    },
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
                    ScheduledMessagesChip(schedule: viewModel.schedule, action: showScheduledMessages)
                    if !viewModel.pendingUploads.isEmpty {
                        ChatPendingUploadsView(
                            uploads: viewModel.pendingUploads,
                            onRetry: { upload in Task { await viewModel.retryUpload(upload) } },
                            onDismiss: { upload in Task { await viewModel.dismissUpload(upload) } }
                        )
                    }
                    ChatScreenInputBox(
                        isFocused: $isInputFocused,
                        text: draftBinding,
                        isEnabled: viewModel.canSend,
                        canAttach: viewModel.canAttach,
                        allowsFileAttachments: env.attachmentSettings.accessFromFiles,
                        autofocusAllowed: env.interfaceSettings.chatAutofocus,
                        attachmentLimit: 8,
                        tray: viewModel.tray,
                        editingMessage: editingMessage,
                        replyingToMessage: replyingToMessage,
                        replyAuthorName: { message in
                            viewModel.isGroupChat && !message.nick.isEmpty ? message.nick : viewModel.title
                        },
                        onCancelEditing: {
                            editingMessage = nil
                        },
                        onCancelReplying: {
                            replyingToMessage = nil
                        },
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
                        voiceNotes: ComposerVoiceNotes(
                            isInCall: { env.calls?.hasLiveCall ?? false },
                            callChanges: env.calls?.objectWillChange,
                            send: { url, milliseconds in
                                await viewModel.sendVoiceNote(fileURL: url, durationMilliseconds: milliseconds)
                            }
                        ),
                        stickers: ComposerStickers(library: viewModel.stickerLibrary, send: viewModel.sendSticker),
                        forwarding: viewModel.pendingForward,
                        onCancelForwarding: { viewModel.pendingForward = nil }
                    )
                    .environment(\.composerLinkPreviews, viewModel.linkPreviews)
                }
            }
        }
        .padding(.horizontal, SharedStyle.Space.x16)
        .padding(.vertical, SharedStyle.Composer.barPadding)
        // One bar under the composer, down to the screen's edge: without it
        // the rows scrolled between and around the field's and buttons' pills.
        .background {
            Rectangle()
                .fill(.bar)
                .overlay(alignment: .top) { Divider() }
                .ignoresSafeArea(edges: .bottom)
        }
        .onGeometryChange(for: CGFloat.self) { geometry in
            geometry.size.height
        } action: { newHeight in
            composerHeight = newHeight
        }
    }

    /// `@…` suggestions floating over the composer.
    @ViewBuilder
    var mentionSuggestions: some View {
        if let room = viewModel.room, room.gate == nil, let query = RoomMentions.activeQuery(in: viewModel.draftText) {
            let candidates = RoomMentions.suggestions(for: query.text, candidates: room.state.mentionCandidates, excluding: room.state.me.nick, limit: 6)
            let everyone = RoomMentions.everyoneMatches(query.text, label: MentionSuggestionsView.everyoneLabel)
            if !candidates.isEmpty || everyone {
                MentionSuggestionsView(candidates: candidates, offersEveryone: everyone, colorOf: room.authors.color(forNick:)) { nick in
                    viewModel.setDraftText(RoomMentions.complete(viewModel.draftText, query: query, nick: nick))
                }
                .padding(.horizontal, SharedStyle.Space.x16)
                .padding(.bottom, composerHeight + SharedStyle.Space.x8)
                .transition(.opacity)
            }
        }
    }

    /// The picked messages' actions in the composer's place; each ends the selection.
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
                editingMessage = nil
                replyingToMessage = message
                isInputFocused = true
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
