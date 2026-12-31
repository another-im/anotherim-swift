// The page's extensions read its private @State and helpers; splitting them over
// files would make all of that module-internal for the sake of a line count.
// swiftlint:disable file_length

import SwiftfulRouting
import SwiftUI
import UIKit

/// The chat page: the history list (develop's `ScrollEngineListView` over the view model's rows, untouched), the
/// composer or a gate in its place, the own bar (`kitBar`) with the identity, the tools and the own menu, the strips
/// under it, the jump to the latest, the older page's pill, the sheets and the modals.
struct ChatScreen: View {
    @Environment(\.router) private var router
    @Environment(\.chatPane) private var chatPane
    @Environment(\.isChatPaneRoot) private var isChatPaneRoot
    @Environment(\.replaceChat) private var replaceChat
    @Environment(\.isChatPaneCovered) private var isChatPaneCovered
    @Environment(\.isWideWindow) private var isWideWindow
    @Environment(\.docksApps) private var docksApps
    @EnvironmentObject private var env: AppEnvironment
    @StateObject private var viewModel: ChatViewModel
    /// Tells a page pushed over the screen from the screen going (ChatScreenHold.swift).
    @StateObject private var hold: ChatScreenHold
    /// Whether the composer has the keyboard. Plain state, not a
    /// FocusState: the composer on a Mac or an iPad is a UIKit view
    /// (ChatComposerField), which SwiftUI's focus does not reach, and a
    /// FocusState no SwiftUI field is bound to stays false.
    @State private var isInputFocused = false
    @State private var showsSecretVerify = false
    /// On top: no page pushed over it in the pane (Esc is that page's).
    @State private var isOnTop = false
    @State private var hasAppeared = false

    @State private var inputHeight: CGFloat = 0
    /// The padlock's "Not encrypted" picked: asked before it is put in force.
    @State private var confirmingEncryptionOff = false
    @State private var asksLobbyChoice = false
    /// the bar with its strips, the list's top inset
    @State private var barHeight: CGFloat = 0
    @State private var scrollCommand: ScrollEngineScrollCommand<ChatScreenItem.ID> = .none
    @State private var scrollCommandToken: UInt64 = 0
    @State private var isAtBottom = true
    @State private var isDropTargeted = false
    @State private var editingMessage: TackyMessage?
    @State private var replyingToMessage: TackyMessage?
    @State private var historyMessage: TackyMessage?
    @State private var xmlMessage: TackyMessage?
    /// a file's Share… from the message menu
    @State private var shareFile: AttachmentFileItem?
    @State private var rejoinPrompt: RoomJoinError?
    /// Report…'s sheet, from a message (ReportSheet.swift).
    @State private var reportRequest: ReportRequest?
    @State private var blockQuestion: BlockQuestion?
    /// A room's channel: what of it reaches us (Muc2ChannelNotify.swift).
    @State private var showsChannelNotify = false
    /// Settings › Interface's "Format text" (`MessageStyling`), read here so
    /// the list measures every row again when it is turned over.
    @AppStorage(MessageStyling.defaultsKey) private var stylingOn = true
    @State private var rejoinText = ""

    /// the most files the composer's tray holds
    static let attachmentLimit = 8

    /// a room the engine shows no switch for (`offered`, never for a MUX channel) offers no "Not encrypted"
    static func offersEncryptionOff(_ status: TackyTypes.OmemoRoomStatus?) -> Bool {
        status?.offered != false
    }

    /// a MUX channel's message that could not be encrypted never goes in the clear (`channel`)
    static func offersPlaintextFallback(_ status: TackyTypes.OmemoRoomStatus?) -> Bool {
        status?.channel != true
    }

    init(viewModel: ChatViewModel) {
        _viewModel = StateObject(wrappedValue: viewModel)
        _hold = StateObject(wrappedValue: ChatScreenHold(chat: viewModel))
    }

    var body: some View {
        roomPresentation(chatBody)
    }

    private var chatBody: some View {
        ScrollEngineListView(
            items: viewModel.markedItems,
            cellContent: cellContent,
            isLoadingOlder: viewModel.isLoadingOlder,
            // On top of the device's own safe area, which the collection
            // view adds itself (it ignores SwiftUI's): the bar and its
            // banners, the composer.
            contentInsets: .init(
                top: barHeight + SharedStyle.Bubble.rowGap(),
                left: 0,
                bottom: inputHeight + SharedStyle.Composer.gapAbove,
                right: 0
            ),
            scrollCommand: scrollCommand,
            scrollCommandToken: scrollCommandToken,
            // "Format text" turned over: every styled row is another height; a secret chat encrypted or ended: a
            // row's Reply, Edit and Delete come and go
            measureToken: (stylingOn ? 1 : 0) + (viewModel.isSecretChat && viewModel.canSend ? 2 : 0),
            onReachedTop: viewModel.loadOlder,
            onIsAtBottomChanged: { atBottom in
                isAtBottom = atBottom
                viewModel.setAtBottom(atBottom)
            },
            readerPlace: viewModel.readerPlace,
            onReaderPlaceChanged: { viewModel.readerPlace = $0 },
            onRowsShown: viewModel.rowsShown
        )
        .tapsKeyboardAway($isInputFocused)
        .ignoresSafeArea(.container, edges: [.top, .bottom])
        .safeAreaInset(edge: .bottom, spacing: 0) {
            composer
        }
        .gradientBackground()
        .overlay(alignment: .top) {
            historyPill
                .padding(.top, barHeight + SharedStyle.Space.x8)
        }
        .overlay {
            if showsJumpButton, !viewModel.search.isOpen {
                jumpButton
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if viewModel.search.isOpen {
                ChatSearchSteps(search: viewModel.search)
                    .padding(.trailing, SharedStyle.Space.x12)
                    .padding(.bottom, inputHeight + SharedStyle.Space.x8)
            } else if !viewModel.mentions.isEmpty || viewModel.unreadAgain > 0 {
                // over jump to latest when it shows, else in its place; the edited ones over the mentions
                VStack(spacing: SharedStyle.Space.x12) {
                    if viewModel.unreadAgain > 0 {
                        editedButton
                    }
                    if !viewModel.mentions.isEmpty {
                        mentionButton
                    }
                }
                .padding(.trailing, SharedStyle.Space.x12)
                .padding(.bottom, inputHeight + SharedStyle.Space.x8 + (showsJumpButton ? SharedStyle.Size.floatingButton + SharedStyle.Space.x12 : 0))
            }
        }
        .animation(.default, value: viewModel.mentions.isEmpty)
        .animation(.default, value: viewModel.unreadAgain)
        .overlay(alignment: .bottom) {
            mentionOverlay
        }
        .background {
            escapeKey
        }
        .kitBar(
            leading: {
                if !viewModel.search.isOpen {
                    headerLeading
                }
            },
            title: {
                if viewModel.search.isOpen {
                    ChatSearchField(search: viewModel.search)
                } else {
                    headerIdentity
                }
            },
            trailing: {
                if !isSelecting, !viewModel.search.isOpen {
                    headerTrailing
                }
            },
            strip: { topSurface },
            onHeight: { height in
                if barHeight != height { barHeight = height }
            }
        )
        .overlay {
            if viewModel.isInitialLoading && viewModel.items.isEmpty {
                ProgressView()
            } else if viewModel.secret != nil, viewModel.items.isEmpty {
                SecretChatEmpty(name: viewModel.title)
                    .padding(.top, barHeight)
                    .padding(.bottom, inputHeight)
            }
        }
        .overlay {
            if isDropTargeted {
                SharedStyle.Colors.Background.light
                    .opacity(0.6)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
        .onDrop(
            of: [.item],
            delegate: ChatDropTarget(
                isTargeted: $isDropTargeted,
                offeredTypes: takesDroppedFiles ? (env.attachmentSettings.accessFromFiles ? ChatDrop.offeredTypes : [.image]) : [],
                onDrop: takeDropped
            )
        )
        .animation(SharedStyle.Motion.bar, value: showsTopSurface)
        .onChange(of: viewModel.scrollRequest) { _, request in
            guard let request else { return }
            scrollCommand = .scrollToItem(id: request.id, position: request.position, animated: request.animated)
            scrollCommandToken &+= 1
        }
        // ⌘F: from inside the chat, or with no list beside it, this chat's search
        .focusedValue(\.chatSearchOpener, viewModel.isSecretChat ? nil : ChatSearchOpener(open: viewModel.search.open))
        .focusedSceneValue(\.chatSearchOpener, isWideWindow || viewModel.isSecretChat ? nil : ChatSearchOpener(open: viewModel.search.open))
        .sharedSheet(isPresented: $showsChannelNotify) {
            if let room = channelNotifyRoom {
                Muc2ChannelNotifySheet(
                    api: try? env.api(), owner: viewModel.owner, room: room, channel: RoomAddress.room(viewModel.chatJID),
                    roomHasDefaults: env.muc2.room(viewModel.owner, room)?.features?.contains(Muc2Abilities.defaultsFeature) == true
                )
            }
        }
        .onChange(of: chatPane?.latestRequests) {
            if isChatPaneRoot { jumpToLatest() }
        }
        .onChange(of: viewModel.clearJoinAsk) {
            askClearJoin()
        }
        .onChange(of: viewModel.movedTo) { _, jid in
            if let jid { followMove(to: jid) }
        }
        .onChange(of: viewModel.isGone) { _, gone in
            if gone { close() }
        }
        // a refusal may come before the screen is up
        .onChange(of: viewModel.lastError, initial: true) { _, error in
            guard let error else { return }
            router.showStatusToast(.warning(title: error))
            viewModel.clearLastError()
        }
        .onChange(of: viewModel.isBlocked) { _, blocked in
            if blocked {
                editingMessage = nil
                replyingToMessage = nil
                isInputFocused = false
            }
        }
        .sharedSheet(isPresented: $showsSecretVerify, onDismiss: { viewModel.secret?.closeCheck() }, content: {
            if let secret = viewModel.secret {
                VerifySheet(subject: .secretChat(secret, name: viewModel.title))
                    .environmentObject(env)
            }
        })
        .sharedSheet(item: $historyMessage) { message in
            MessageHistorySheet(load: { try await viewModel.revisions(of: message) })
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(item: $shareFile) { item in
            AttachmentShareSheet(items: [item.url])
        }
        .sharedSheet(item: $xmlMessage) { message in
            MessageXMLSheet(load: { try await viewModel.rawXML(of: message) })
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .onAppear {
            hasAppeared = true
            showOrCover()
        }
        .onChange(of: viewModel.search.isOpen) { _, isOpen in
            if isOpen { isInputFocused = false }
        }
        .task {
            await env.avatars.watch(viewModel.peer, account: viewModel.owner)
        }
        .onDisappear {
            hasAppeared = false
            showOrCover()
        }
        .onChange(of: isChatPaneCovered) {
            showOrCover()
        }
        .onChange(of: isOnTop ? env.webxdc.parcel?.id : nil, initial: true) { takeParcel() }
    }

    private func showOrCover() {
        let shown = hasAppeared && !isChatPaneCovered
        if shown {
            hold.appeared()
        } else {
            hold.disappeared()
            if isChatPaneCovered { isInputFocused = false }
        }
        isOnTop = shown
    }
}

// MARK: - Group chat presentation
private extension ChatScreen {
    /// What a group chat adds to the page (GROUPCHATS-SPEC.md §5.4): its
    /// toasts, the CAPTCHA and occupant sheets, the rejoin prompts. Apart from the page's own chain, so neither grows too long
    /// for the type checker.
    func roomPresentation(_ content: some View) -> some View {
        content
            .onChange(of: viewModel.room?.lastError) { _, error in
                guard let error else { return }
                router.showStatusToast(.warning(title: error))
                viewModel.room?.lastError = nil
            }
            .onChange(of: viewModel.room?.toast) { _, toast in
                guard let toast else { return }
                router.showStatusToast(.normal(iconName: "person.3", title: toast))
                viewModel.room?.toast = nil
            }
            .onChange(of: viewModel.room?.didForget) { _, forgot in
                if forgot == true { close() }
            }
            .sharedSheet(isPresented: captchaBinding) {
                if let room = viewModel.room, let challenge = room.captcha {
                    RoomCaptchaSheet(challenge: challenge, onAnswer: { values in
                        Task { await room.answerCaptcha(values) }
                    }, onCancel: {
                        Task { await room.cancelCaptcha() }
                    })
                }
            }
            .onChange(of: isOnTop && viewModel.room?.state.lobbyChoice == "ask", initial: true) { _, asks in
                guard asks, let room = viewModel.room else { return }
                asksLobbyChoice = true
                // once: closing the app on the question asks nothing again
                Task { await room.chooseLobby("dismiss") }
            }
            .alert(String(localized: "Muc2.lobbyChoice.title", defaultValue: "Keep encrypting your messages?"), isPresented: $asksLobbyChoice) {
                Button(String(localized: "Muc2.lobbyChoice.encrypt", defaultValue: "Keep encrypting"), role: .cancel) {
                    Task { await viewModel.room?.chooseLobby("encrypt") }
                }
                Button(String(localized: "Muc2.lobbyChoice.clear", defaultValue: "Write unencrypted"), role: .destructive) {
                    Task { await viewModel.room?.chooseLobby("clear") }
                }
            } message: {
                Text(String(localized: "Muc2.lobbyChoice.text", defaultValue: "Not everyone here encrypts"))
            }
            .reportSheet($reportRequest)
            .blockQuestion($blockQuestion)
            .alert(
                rejoinPrompt == .passwordRequired
                    ? String(localized: "Rooms.join.password", defaultValue: "Password")
                    : String(localized: "Rooms.nick.title", defaultValue: "Your nickname in this group"),
                isPresented: Binding(get: { rejoinPrompt != nil }, set: { if !$0 { rejoinPrompt = nil } })
            ) {
                if rejoinPrompt == .passwordRequired {
                    SecureField(String(localized: "Rooms.join.password", defaultValue: "Password"), text: $rejoinText)
                } else {
                    TextField(String(localized: "Rooms.nick.placeholder", defaultValue: "Nickname"), text: $rejoinText)
                }
                Button(.globalCancel, role: .cancel) {}
                Button(String(localized: "Rooms.gate.join", defaultValue: "Join")) {
                    guard let room = viewModel.room else { return }
                    let text = rejoinText.trimmingCharacters(in: .whitespacesAndNewlines)
                    let isPassword = rejoinPrompt == .passwordRequired
                    Task {
                        if isPassword {
                            await room.rejoin(password: text)
                        } else if !text.isEmpty {
                            await room.rejoin(nick: text)
                        }
                    }
                }
            } message: {
                Text(rejoinPrompt == .passwordRequired
                    ? rejoinPrompt?.message ?? ""
                    : "")
            }
    }
}

// MARK: - Rows
private extension ChatScreen {
    func longWays(_ message: TackyMessage) -> ChatLongWays {
        ChatLongWays(
            asFile: viewModel.canSendAsFile(message) ? { viewModel.sendAsFile(message) } : nil,
            parts: viewModel.partCount(message),
            split: { viewModel.split(message) }
        )
    }

    @ViewBuilder
    func cellContent(_ item: ChatScreenItem) -> some View {
        switch item {
        case .message(let container):
            let message = container.message
            ChatMessageRow(
                avatars: env.avatars,
                owner: viewModel.owner,
                chat: viewModel.peer,
                container: withNickMentions(container),
                canRetry: viewModel.canRetry(message),
                canReply: viewModel.canReply(message),
                canReact: viewModel.canReact(message),
                canEdit: viewModel.canEdit(message),
                canRetract: viewModel.canRetract(message),
                canForward: viewModel.canForward(message),
                allowsPlaintextFallback: viewModel.allowsPlaintextFallback(message) && Self.offersPlaintextFallback(viewModel.room?.state.omemoStatus),
                replyAuthor: viewModel.replyAuthorName(for: message),
                onRetry: { viewModel.retry(message) },
                onUnblock: { Task { await viewModel.unblock() } },
                longWays: longWays(message),
                onReply: {
                    editingMessage = nil
                    replyingToMessage = message
                    isInputFocused = true
                },
                onOpenReply: {
                    viewModel.gotoReply(message)
                },
                onReact: { emoji in
                    viewModel.react(emoji, on: message)
                },
                onEdit: {
                    replyingToMessage = nil
                    editingMessage = message
                },
                onForward: {
                    Task { @MainActor in
                        await Task.yield()
                        showForward([message])
                    }
                },
                onDelete: {
                    confirmDelete([message])
                },
                onPlaintextFallback: { confirmSendUnencrypted(message) },
                onCopy: { viewModel.copyBody(message) },
                onDeleteHere: { viewModel.deleteForMe([message]) },
                authors: viewModel.room?.authors ?? RoomAuthorsModel.none,
                isGroupChat: viewModel.isGroupChat,
                canModerate: viewModel.canModerate(message),
                canDeleteForMe: viewModel.canDeleteForMe(message),
                emoji: EmojiPreferences.for(environment: env),
                reactorName: viewModel.reactorName,
                onOpenAuthor: {
                    guard viewModel.isGroupChat, !message.nick.isEmpty else { return }
                    showMemberCard(message.nick)
                },
                onOpenLink: openBodyLink,
                seenBy: { viewModel.seenBy(container.config.readBy, reactions: message.retracted ? [] : ChatReactionKind.kinds(message.reactions)) },
                onOpenReader: viewModel.room == nil ? nil : { openReader($0) },
                onAcceptInvite: { acceptInvite(message) },
                onDeclineInvite: {
                    viewModel.declineInvite(message)
                },
                onJoinCall: { video in
                    joinCall(from: message, video: video)
                },
                onDeclineCall: {
                    viewModel.declineCall(message)
                },
                callBack: viewModel.callBack,
                onShowHistory: {
                    Task { @MainActor in
                        await Task.yield()
                        historyMessage = message
                    }
                },
                onViewXML: { showXML(of: message) },
                pins: viewModel.pinMenu(message),
                onPin: { shared in shared ? viewModel.pins.pinShared(message) : viewModel.pins.pin(message) },
                onUnpin: { unpin(message) },
                onCopyImage: { copyImage(message) },
                onToggleSelection: {
                    isInputFocused = false
                    viewModel.selection.toggle(message)
                },
                canReport: !viewModel.isPrivateChat
                    && ReportRequest.offers(message, chat: viewModel.peer, account: viewModel.owner, isRoom: viewModel.isGroupChat),
                onReport: {
                    report(message)
                },
                hiding: { viewModel.hideMenu(message) },
                onHide: { viewModel.hide($0, on: message) },
                replyTarget: viewModel.replyTarget(for: message),
                join: viewModel.bubbleJoins.join(for: item.id),
                fileEntries: { fileEntries(message) },
                onAction: { if viewModel.press($0, on: message) { jumpToLatest() } },
                onResponse: { if viewModel.choose($0, on: message) { jumpToLatest() } }
            )
            .onChange(of: message.unreadAgain) { viewModel.sawEdited(message) }
            // A cell's hosting configuration starts from an environment of its own.
            .environment(\.chatCardActions, cardActions)
            .environment(\.attachmentStates, viewModel.attachmentStates)
            .environment(\.chatAudio, viewModel.audio)
            .environment(\.chatForGoto, viewModel)

        case .unreadableRun(let run):
            ChatUnreadableRunRow(run: run)
                // messages this device cannot read on screen: the account's other devices are asked for this chat first
                .onAppear { env.historySync.askChat(viewModel.owner, chat: viewModel.chatJID) }

        case .notice(let notice):
            let pinned = ChatPinsModel.pinnedTimestamp(of: notice.message)
            ChatNoticeRow(
                notice: notice, peerName: viewModel.title,
                onTap: pinned > 0 ? { viewModel.goto(timestamp: pinned) } : nil
            )

        case .daySeparator(let separator):
            ChatDayRow(separator: separator)

        case .newMessages:
            ChatNewMessagesRow()

        case .unreadableAbove:
            ChatUnreadableAboveRow()
        }
    }
}

// MARK: - Composer and header
private extension ChatScreen {
    @ViewBuilder
    var composer: some View {
        Group {
            if isSelecting {
                selectionBar
            } else if viewModel.search.isOpen {
                ChatSearchPanel(search: viewModel.search)
            } else if viewModel.isBlocked {
                ChatBlockedGate(isPrivateChat: viewModel.isPrivateInRoom) {
                    Task { await viewModel.unblock() }
                }
            } else if let secret = viewModel.secret, !secret.takesWords {
                SecretChatGate(
                    secret: secret, name: viewModel.title,
                    left: env.secretsLeft.contains(SecretChat.key(viewModel.owner.rawValue, viewModel.chatJID)), act: secretAct
                )
            } else if presenceGate != .open {
                ChatPresenceGate(
                    state: presenceGate,
                    name: viewModel.title,
                    onAsk: {
                        Task { try? await env.api().rosterAdd(viewModel.owner.rawValue, jid: viewModel.peer.rawValue) }
                    }
                )
            } else if let room = viewModel.room, let gate = room.gate {
                RoomComposerGate(
                    gate: gate,
                    onPrimary: { openGate(gate, room: room) },
                    onChangeNick: { askNick(room) },
                    onRemove: { Task { await room.removeDestroyed() } },
                    onAltRoom: { openAltRoom(room) }
                )
            } else {
                VStack(spacing: SharedStyle.Space.x4) {
                    if !viewModel.pendingUploads.isEmpty {
                        ChatPendingUploadsView(
                            uploads: viewModel.pendingUploads,
                            onRetry: { upload in Task { await viewModel.retryUpload(upload) } },
                            onDismiss: { upload in Task { await viewModel.dismissUpload(upload) } }
                        )
                    }
                    if viewModel.entry?.isClear(omemo: viewModel.room?.state.omemo) == true {
                        Text(OMEMOChatWords.bridged)
                            .font(SharedStyle.Fonts.caption.weight(.semibold))
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                            .accessibilityIdentifier("chat.notEncrypted")
                    }
                    ChatComposer(
                        isFocused: $isInputFocused,
                        text: draftBinding,
                        isEnabled: viewModel.canSend,
                        canAttach: viewModel.canAttach,
                        isTextOnly: viewModel.isSecretChat,
                        allowsFileAttachments: env.attachmentSettings.accessFromFiles,
                        autofocusAllowed: env.interfaceSettings.chatAutofocus,
                        attachmentLimit: Self.attachmentLimit,
                        tray: viewModel.tray,
                        editingMessage: editingMessage,
                        replyingToMessage: replyingToMessage.map(viewModel.current),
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
                        onSend: { text, replyTo, options in
                            let sent = if viewModel.pendingForward != nil {
                                await viewModel.sendPendingForward(comment: text, options: options)
                            } else if !viewModel.tray.isEmpty {
                                await viewModel.sendTray(text, replyTo: replyTo, options: options)
                            } else {
                                await viewModel.sendMessage(text, replyTo: replyTo, options: options)
                            }
                            // one's own message is waited for at the newest row, wherever the reader was
                            if sent { jumpToLatest() }
                            return sent
                        },
                        voiceNotes: viewModel.isSecretChat ? nil : ComposerVoiceNotes(
                            isInCall: { env.calls?.hasLiveCall ?? false },
                            callChanges: env.calls?.objectWillChange,
                            send: { url, milliseconds in
                                jumpToLatest()
                                await viewModel.sendVoiceNote(fileURL: url, durationMilliseconds: milliseconds)
                            }
                        ),
                        stickers: viewModel.isSecretChat ? nil : ComposerStickers(library: viewModel.stickerLibrary) { sticker, replyTo in
                            let sent = await viewModel.sendSticker(sticker, replyTo: replyTo)
                            if sent { jumpToLatest() }
                            return sent
                        },
                        forwarding: viewModel.pendingForward,
                        onCancelForwarding: { viewModel.pendingForward = nil },
                        onDropFiles: takeDropped,
                        sendAsFace: viewModel.sendAs.others.isEmpty || viewModel.isSecretChat
                            ? nil
                            : ChatSendAsFace(sendAs: viewModel.sendAs, avatars: env.avatars, onPick: sendAs)
                    )
                    .environment(\.composerLinkPreviews, viewModel.linkPreviews)
                }
            }
        }
        .padding(.horizontal, SharedStyle.Space.x8)
        .padding(.vertical, viewModel.search.isOpen && !isSelecting ? 0 : SharedStyle.Composer.barPadding)
        // One bar under the composer, down to the screen's edge: without it
        // the rows scrolled between and around the field's and buttons' pills.
        .background {
            Rectangle()
                .fill(.bar)
                .overlay(alignment: .top) { KitBarRule() }
                .ignoresSafeArea(edges: .bottom)
        }
        .onGeometryChange(for: CGFloat.self) { geometry in
            geometry.size.height
        } action: { newHeight in
            inputHeight = newHeight
        }
    }

    /// where the composer would take a picked or a pasted file
    var takesDroppedFiles: Bool {
        !isSelecting && !viewModel.isBlocked && presenceGate == .open && viewModel.room?.gate == nil
            && editingMessage == nil && viewModel.pendingForward == nil
            && viewModel.canSend && viewModel.canAttach
    }

    func takeDropped(_ providers: [NSItemProvider]) {
        let allowsFiles = env.attachmentSettings.accessFromFiles
        Task { await viewModel.takeDropped(providers, allowsFiles: allowsFiles, limit: Self.attachmentLimit) }
    }

    /// Settings' "Ask to be a contact before messaging", or a bounce (ChatPresenceGate.swift).
    var presenceGate: ChatPresenceGateState {
        .state(
            standing: viewModel.subscriptionStanding,
            isRoom: viewModel.isGroupChat,
            isSelfChat: viewModel.isSelfChat,
            bounced: viewModel.strangerBounced,
            askFirst: env.privacySettings.isOn(.contactsFirst, account: viewModel.owner),
            behindGateway: viewModel.isBehindGateway
        )
    }

    /// The composer's words, edited through the view model so the draft rule hears every keystroke.
    var draftBinding: Binding<String> {
        Binding(
            get: { viewModel.draftText },
            set: { viewModel.setDraftText($0) }
        )
    }

    /// The tools at the header's trailing edge (anotherim-js chat-view.ts
    /// `.tools`): a room's people, the call button (a voice call, the camera
    /// turned on in it), and the menu, after the padlock (`#lockButton`) on every
    /// device (the user, 2026-11-10: on the iPhone too, "exactly like in
    /// anotherim-js"): a tap opens the OMEMO keys, a long press or a right
    /// click chooses the encryption, turning it off only once confirmed
    /// (`#lockSelector`, `#disableEncryption`). The wide window adds the
    /// info panel's switch, Telegram for macOS's.
    var headerTrailing: some View {
        HStack(spacing: 0) {
            if let padlock = headerPadlock {
                KitBarButton(
                    systemImage: padlock.systemImage,
                    label: padlock.label,
                    tint: padlock.tint ?? SharedStyle.Colors.Elements.active,
                    hasHoldMenu: true,
                    action: showEncryptionDetails
                )
                .kitHoldMenu { encryptionChoice }
                .accessibilityHint(ProcessInfo.processInfo.isMacCatalystApp
                    ? String(localized: "Chat.lock.hintMac", defaultValue: "Opens the OMEMO keys; right-click to choose the encryption")
                    : String(localized: "Chat.lock.hint", defaultValue: "Opens the OMEMO keys; hold to choose the encryption"))
                .accessibilityIdentifier("chat.header.lock")
                .encryptionOffDialog(isPresented: $confirmingEncryptionOff, room: viewModel.room?.state) {
                    if viewModel.encryptionSwitch == true { viewModel.toggleEncryption() }
                }
            }
            if let room = viewModel.room {
                KitBarButton(systemImage: "person.2", label: String(localized: "Rooms.members.title", defaultValue: "Members")) {
                    showMembers(room)
                }
            }
            if let room = viewModel.room, room.isOnline, room.state.me.isPresent, !room.state.call.joined {
                KitBarButton(systemImage: "phone", label: String(localized: "Rooms.call.start", defaultValue: "Group call")) {
                    callInRoom(room, join: room.state.call.active)
                }
            }
            if viewModel.canCall {
                KitBarButton(systemImage: "phone", label: String(localized: "Chat.call", defaultValue: "Call")) {
                    viewModel.startCall()
                }
                .accessibilityIdentifier("chat.header.call")
            }
            if isWideWindow {
                KitBarButton(systemImage: "sidebar.right", label: String(localized: "Chat.info.toggle", defaultValue: "Info"), isOn: isInfoPanelOpen) {
                    showConversationInfo()
                }
                .accessibilityIdentifier("chat.header.infoPanel")
            }
            KitMenuButton(entries: { headerMenu }, identifier: "chat.header.menu", label: {
                KitBarGlyph(systemImage: "ellipsis")
            })
            .accessibilityLabel(String(localized: "Chat.menu", defaultValue: "More"))
        }
    }

    /// The picture, the name and the line under it, as one button to the
    /// chat's info; in selection mode the count alone.
    @ViewBuilder
    var headerIdentity: some View {
        if isSelecting {
            KitBarTitle(title: selectionTitle)
        } else {
            ChatHeaderIdentity(
                name: viewModel.title,
                address: headerAddress,
                line: headerLine,
                infoLabel: viewModel.room != nil
                    ? String(localized: "Rooms.info.title", defaultValue: "Group info")
                    : viewModel.isPrivateInRoom
                    ? String(localized: "Rooms.member.title", defaultValue: "Member")
                    : String(localized: .contactInfoTitle),
                action: showConversationInfo
            ) {
                if let room = viewModel.privateRoom {
                    PrivateChatAvatar(room: room, nick: viewModel.privateNick, avatars: env.avatars)
                } else {
                    PeerAvatarView(
                        avatars: env.avatars, jid: viewModel.peer, account: viewModel.owner, iconSize: .small,
                        letterSource: viewModel.isSelfChat ? nil : viewModel.title, isRoom: viewModel.isGroupChat
                    )
                }
            }
        }
    }

    /// a stranger's address under the name they chose (`ChatEntry.strangerAddress`)
    var headerAddress: String? {
        viewModel.entry?.strangerAddress.flatMap { $0 == viewModel.title ? nil : $0 }
    }

    var headerLine: ChatHeaderLine {
        var line: ChatHeaderLine
        if viewModel.isPrivateInRoom {
            line = .privateMessage(room: viewModel.privateRoomName)
        } else if let secret = viewModel.secret {
            line = viewModel.isBlocked
                ? .contact(presence: viewModel.peerPresence.line, isTyping: false, isBlocked: true)
                : .secret(SecretWords.header(secret.phase, failure: secret.failure, name: viewModel.title, isAway: secret.isAway))
            line.secretLock = secret.takesWords
        } else if let room = viewModel.room {
            line = .room(subtitle: room.subtitle, short: room.shortSubtitle, typists: room.state.typingNicks(now: room.now))
        } else {
            let presence = viewModel.peerPresence
            line = .contact(presence: presence.line, isTyping: presence.isTyping, isBlocked: viewModel.isBlocked)
        }
        line.timer = viewModel.disappearingSeconds
        return line
    }

    /// the padlock's long press: the chat's encryption, the one in force ticked, off only once confirmed
    var encryptionChoice: [KitMenuEntry] {
        var entries: [KitMenuEntry] = []
        if viewModel.room?.state.omemo?.isHeld == true {
            entries.append(.item(KitMenuItem(id: "lock.none", title: OMEMOChatWords.turnOff, systemImage: "lock.open") { confirmingEncryptionOff = true }))
        } else if let enabled = viewModel.encryptionSwitch {
            entries.append(.item(KitMenuItem(
                id: "lock.omemo", title: String(localized: "Chat.lock.omemo", defaultValue: "Encrypted (OMEMO)"), systemImage: "lock", isChecked: enabled
            ) {
                if !enabled { viewModel.toggleEncryption() }
            }))
            if Self.offersEncryptionOff(viewModel.room?.state.omemo) {
                entries.append(.item(KitMenuItem(
                    id: "lock.none", title: String(localized: "Chat.lock.none", defaultValue: "Not encrypted"), systemImage: "lock.open", isChecked: !enabled
                ) {
                    if enabled { confirmingEncryptionOff = true }
                }))
            }
        }
        entries.append(keysItem)
        return entries
    }

    var keysItem: KitMenuEntry {
        .item(KitMenuItem(id: "keys", title: String(localized: .omemoSecurityTitle), systemImage: "key", action: showEncryptionDetails))
    }

    var headerPadlock: ChatHeaderPadlock? {
        viewModel.room != nil
            ? ChatHeaderPadlock(roomSwitch: viewModel.encryptionSwitch, isHeld: viewModel.room?.state.omemo?.isHeld == true)
            : ChatHeaderPadlock(security: viewModel.securityState)
    }

    /// The wide window's info panel is open beside this chat: its switch wears the accent.
    var isInfoPanelOpen: Bool {
        isChatPaneRoot && chatPane?.showsInfo == true
    }

    /// the bar's own menu: a group's or a contact's
    var headerMenu: [KitMenuEntry] {
        if let secret = viewModel.secret { return secretMenu(secret) }
        return viewModel.room.map(roomMenu) ?? contactMenu
    }

    func roomMenu(_ room: RoomViewModel) -> [KitMenuEntry] {
        var entries: [KitMenuEntry] = [
            .item(KitMenuItem(id: "info", title: String(localized: "Rooms.info.title", defaultValue: "Group info"), systemImage: "info.circle", action: showConversationInfo)),
            .item(KitMenuItem(id: "members", title: String(localized: "Rooms.members.title", defaultValue: "Members"), systemImage: "person.3") { showMembers(room) }),
            searchItem
        ]
        if room.state.call.joined {
            entries.append(.item(KitMenuItem(
                id: "call.return", title: String(localized: "Rooms.call.open", defaultValue: "Return to the call"), systemImage: "phone.arrow.up.right", action: showGroupCall
            )))
        }
        entries.append(pinItem)
        entries += notifyItems
        entries += disappearingItem
        entries.append(keysItem)
        entries += clearHistoryItem
        entries.append(.separator("leave"))
        entries.append(.item(KitMenuItem(
            id: "leave", title: String(localized: "Rooms.leave", defaultValue: "Leave group"), systemImage: "rectangle.portrait.and.arrow.right", role: .destructive
        ) {
            confirmLeave(room)
        }))
        return entries
    }

    var contactMenu: [KitMenuEntry] {
        var entries: [KitMenuEntry] = [
            .item(KitMenuItem(
                id: "info",
                title: viewModel.isSelfChat
                    ? String(localized: "Chat.header.account", defaultValue: "Account")
                    : viewModel.isPrivateInRoom
                    ? String(localized: "Rooms.member.title", defaultValue: "Member")
                    : String(localized: .contactInfoTitle),
                systemImage: "person.crop.circle",
                action: showConversationInfo
            )),
            searchItem
        ]
        entries.append(pinItem)
        if !viewModel.isSelfChat {
            entries += notifyItems
            entries += disappearingItem
            if viewModel.supportsOMEMO { entries.append(keysItem) }
        }
        entries += clearHistoryItem
        guard !viewModel.isSelfChat else { return entries }
        guard env.supportsBlocking(viewModel.owner) else { return entries }
        if viewModel.isBlocked {
            entries.append(.item(KitMenuItem(id: "unblock", title: BlockQuestion.unblock, systemImage: "hand.raised.slash") {
                Task { await viewModel.unblock() }
            }))
        } else {
            entries.append(.item(KitMenuItem(id: "block", title: BlockQuestion.action, systemImage: "hand.raised.fill", role: .destructive, action: confirmBlock)))
        }
        return entries
    }

    var searchItem: KitMenuEntry {
        .item(KitMenuItem(id: "search", title: String(localized: "Chat.search.menu", defaultValue: "Search"), systemImage: "magnifyingglass", action: viewModel.search.open))
    }

    var pinItem: KitMenuEntry {
        let pinned = viewModel.isPinned
        return .item(KitMenuItem(
            id: "pin",
            title: pinned ? String(localized: "ChatsList.actions.unpin", defaultValue: "Unpin") : String(localized: "ChatsList.actions.pin", defaultValue: "Pin"),
            systemImage: pinned ? "pin.slash" : "pin"
        ) {
            Task { await viewModel.setPinned(!pinned) }
        })
    }

    /// a room's channel's notifications, then the chat's level: all, a room's mentions only, quiet, off for a time
    var notifyItems: [KitMenuEntry] {
        var entries: [KitMenuEntry] = []
        if channelNotifyRoom != nil {
            entries.append(.item(KitMenuItem(id: "notify.channel", title: String(localized: "Muc2.notify.menu", defaultValue: "Channel notifications…"), systemImage: "bell.badge") {
                showsChannelNotify = true
            }))
        }
        let level = viewModel.notifyLevel
        let pick: (ChatNotifyChoice) -> Void = { choice in Task { await viewModel.setNotify(choice) } }
        func tick(_ shown: ChatNotifyLevel, _ choice: ChatNotifyChoice) -> KitMenuEntry {
            .item(KitMenuItem(id: "notify.\(shown)", title: shown.title, systemImage: shown.systemImage, isChecked: level == shown) { pick(choice) })
        }
        var levels = [tick(.all, .all)]
        if viewModel.isGroupChat { levels.append(tick(.mentions, .mentions)) }
        levels.append(tick(.quiet, .quiet))
        levels.append(.item(KitMenuItem(
            id: "notify.off", title: ChatNotifyLevel.off.title, systemImage: ChatNotifyLevel.off.systemImage, isChecked: level == .off,
            children: MuteChoice.all.map { choice in
                .item(KitMenuItem(id: "notify.off.\(choice.id)", title: choice.title) { pick(.off(choice)) })
            }
        )))
        var subtitle = level.title
        if let until = viewModel.entry?.muteEnd, level == .off || level == .mentions {
            let time = ChatNotifyLevel.endWords(until)
            subtitle = String(localized: "Chat.notify.until", defaultValue: "\(level.title) until \(time)")
        }
        entries.append(.item(KitMenuItem(
            id: "notify", title: String(localized: "Chat.notify.title", defaultValue: "Notifications"), subtitle: subtitle, systemImage: level.systemImage, children: levels
        )))
        return entries
    }

    /// The room of a channel whose notifications we choose: a text or voice channel of a room we are a
    /// member of, with no requirements (its client subscribes those whole, and the room's rules skip them).
    var channelNotifyRoom: String? {
        guard let entry = viewModel.entry, !entry.muc2Room.isEmpty, ["text", "voice", ""].contains(entry.muc2Kind),
              entry.requires.isEmpty
        else { return nil }
        let room = RoomAddress.room(entry.muc2Room).lowercased()
        guard env.muc2.isMember(viewModel.owner, room) else { return nil }
        if let channel = env.muc2.channel(viewModel.owner, room: room, jid: viewModel.chatJID), !(channel.requires ?? []).isEmpty {
            return nil
        }
        return room
    }

    /// a line of its own between separators, not red: red is for what removes or blocks the contact
    var clearHistoryItem: [KitMenuEntry] {
        guard viewModel.canClearHistory else { return [] }
        return [.separator("clear"), .item(KitMenuItem(id: "clear", title: ClearHistory.menuTitle, systemImage: "eraser", action: confirmClearHistory))]
    }

    /// the chat's disappearing-messages timer, the one in force ticked: a contact's, or a room's we moderate
    var disappearingItem: [KitMenuEntry] {
        guard viewModel.canSetDisappearing else { return [] }
        let disappearing = viewModel.disappearing
        var choices: [KitMenuEntry] = [.note("disappearing.note", disappearingNote)]
        choices += disappearing.choices.map { seconds in
            .item(KitMenuItem(id: "disappearing.\(seconds)", title: DisappearingWords.label(seconds), isChecked: disappearing.seconds == seconds) {
                Task { await disappearing.set(seconds) }
            })
        }
        return [.item(KitMenuItem(
            id: "disappearing", title: String(localized: "Chat.disappearing.title", defaultValue: "Disappearing Messages"),
            subtitle: DisappearingWords.label(disappearing.seconds), systemImage: "timer", children: choices
        ))]
    }

    /// what a timer does here: with full history on this device keeps a copy; only moderators see a room's
    var disappearingNote: String {
        if env.privacySettings.isOn(.preserveHistory) {
            return String(localized: "Chat.disappearing.note.kept", defaultValue: "Messages vanish this long after sending. A copy stays here.")
        }
        return viewModel.room != nil
            ? String(localized: "Chat.disappearing.note.room", defaultValue: "Messages vanish for every member this long after sending.")
            : String(localized: "Chat.disappearing.note", defaultValue: "Messages vanish on both sides this long after sending.")
    }

    var showsSecurityStatus: Bool {
        viewModel.securityState?.isShown == true
    }

    var roomBanner: RoomPresentation.Banner? {
        viewModel.room?.banner
    }

    var showsTopSurface: Bool {
        showsSecurityStatus || roomBanner != nil || viewModel.pins.current != nil || viewModel.contactRequest.asking != nil
            || viewModel.secret.map(SecretChatStrip.isShown) == true
    }

    /// Everything above the history in one measured stack: its height is the
    /// list's top inset, so ScrollEngine keeps the reader's place whenever a
    /// banner comes or goes (GROUPCHATS-SPEC.md §0 p. 4).
    @ViewBuilder
    var topSurface: some View {
        if showsTopSurface {
            VStack(spacing: 0) {
                ChatRequestBar(request: viewModel.contactRequest, chatName: viewModel.title, headerAddress: headerAddress) {
                    Task { await decline() }
                }
                if let secret = viewModel.secret {
                    SecretChatStrip(secret: secret, name: viewModel.title, act: secretAct)
                }
                if showsSecurityStatus, let state = viewModel.securityState {
                    ChatScreenSecurityStatusView(
                        state: state,
                        action: showEncryptionDetails
                    )
                }
                if let banner = roomBanner, let room = viewModel.room {
                    RoomBannerView(
                        banner: banner,
                        nameOfJID: room.displayName(ofJID:),
                        onRejoin: { rejoin(room) },
                        onJoinCall: {
                            callInRoom(room, join: true)
                        },
                        onShowEncryption: showEncryptionDetails,
                        onDisableEncryption: { confirmingEncryptionOff = true },
                        onShowInfo: showConversationInfo
                    )
                }
                ChatPinnedBar(pins: viewModel.pins, window: viewModel.pinnedRows) { stamp in
                    viewModel.goto(timestamp: stamp)
                }
            }
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }

    /// `@…` suggestions floating over the composer.
    @ViewBuilder
    var mentionOverlay: some View {
        if let room = viewModel.room, room.gate == nil, let query = RoomMentions.activeQuery(in: viewModel.draftText) {
            let candidates = RoomMentions.suggestions(for: query.text, candidates: room.state.mentionCandidates, excluding: room.state.me.nick, limit: 6)
            let everyone = RoomMentions.everyoneMatches(query.text, label: MentionSuggestionsView.everyoneLabel)
            if !candidates.isEmpty || everyone {
                MentionSuggestionsView(candidates: candidates, offersEveryone: everyone, colorOf: room.authors.color(forNick:)) { nick in
                    viewModel.pickMention(nick, for: query)
                }
                .padding(.horizontal, SharedStyle.Space.x16)
                .padding(.bottom, inputHeight + SharedStyle.Space.x8)
                .transition(.opacity)
            }
        }
    }

    /// Swiped away, the sheet only goes: the join still waits, and the
    /// gate's Verify… brings it back (anotherim-js views/room-gate.ts); its
    /// Cancel is what gives the join up.
    var captchaBinding: Binding<Bool> {
        Binding(
            get: { viewModel.room.map { $0.captcha != nil && !$0.isCaptchaHidden } ?? false },
            set: { shown in
                if !shown { viewModel.room?.hideCaptcha() }
            }
        )
    }

    /// the older page's pill: loading, or the error with Retry
    @ViewBuilder
    var historyPill: some View {
        if let error = viewModel.historyError {
            HStack(spacing: SharedStyle.Space.x6) {
                Image(systemName: "exclamationmark.triangle")
                    .accessibilityHidden(true)
                Text(error)
                    .lineLimit(1)
                Button(String(localized: .globalRetry), action: viewModel.retry)
                    .buttonStyle(.plain)
                    .foregroundStyle(SharedStyle.Colors.Elements.active)
            }
            .font(SharedStyle.Fonts.footnote.weight(.medium))
            .foregroundStyle(SharedStyle.Colors.Text.main)
            .padding(SharedStyle.Label.pill)
            .kitGlass(in: Capsule())
        } else if viewModel.isLoadingOlder, !viewModel.items.isEmpty {
            ProgressView()
                .controlSize(.small)
                .padding(SharedStyle.Space.x8)
                .kitGlass(in: Circle())
        }
    }

    var showsJumpButton: Bool {
        !isAtBottom || !viewModel.atTail
    }

    /// jump to latest: a scroll when the window holds the tail, a reload from the newest page when it left it
    func jumpToLatest() {
        if viewModel.atTail {
            scrollCommand = .scrollToBottom(animated: true)
            scrollCommandToken &+= 1
        } else {
            viewModel.resetToBottom()
            scrollCommand = .scrollToBottom(animated: false)
            scrollCommandToken &+= 1
        }
    }

    /// over the mentions' button: the read messages a correction changed late or much, a tap the oldest, which is
    /// then read
    var editedButton: some View {
        KitFloatingButton(
            systemImage: "pencil",
            label: String(localized: "Chat.nextEdited", defaultValue: "Next edited message"),
            badge: UInt64(viewModel.unreadAgain),
            action: viewModel.gotoNextEdited
        )
        .accessibilityIdentifier("chat.nextEdited")
        .transition(.scale.combined(with: .opacity))
    }

    /// over the jump to the latest (style guide 4в3): the mentions of us not seen yet, a tap the oldest, held Mark
    /// all mentions as read
    var mentionButton: some View {
        KitFloatingButton(systemImage: "at", label: ChatMentions.nextTitle, badge: UInt64(viewModel.unreadMentions.count), action: viewModel.gotoNextMention)
            .kitHoldMenu {
                [.item(KitMenuItem(id: "mentions.read", title: ChatMentions.markReadTitle, systemImage: "checkmark.circle", action: viewModel.markMentionsRead))]
            }
            .accessibilityAction(named: ChatMentions.markReadTitle, viewModel.markMentionsRead)
            .accessibilityIdentifier("chat.nextMention")
            .transition(.scale.combined(with: .opacity))
    }

    var jumpButton: some View {
        KitFloatingButton(systemImage: "chevron.down", label: String(localized: "Chat.jumpToLatest", defaultValue: "Go to the latest message"), action: jumpToLatest)
        .accessibilityIdentifier("chat.jumpToLatest")
        .padding(.trailing, SharedStyle.Space.x12)
        .padding(.bottom, inputHeight + SharedStyle.Space.x8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
    }
}

// MARK: - Selection mode (ChatSelection.swift)
private extension ChatScreen {
    var isSelecting: Bool {
        viewModel.selection.isActive
    }

    /// Back off the chat: its pane emptied when it is the pane's, else popped.
    func close() {
        if isChatPaneRoot {
            chatPane?.close()
        } else {
            router.dismissScreen()
        }
    }

    /// Esc, the chat at the root of the wide window's pane and on top: one
    /// step back at a time, as Telegram for macOS takes it.
    @ViewBuilder
    var escapeKey: some View {
        if isChatPaneRoot, isOnTop {
            Button("", action: escape)
                .keyboardShortcut(.cancelAction)
                .opacity(0)
                .accessibilityHidden(true)
        }
    }

    func escape() {
        // A sheet, a modal or the call over the window: a key it does not
        // take itself comes down the responder chain to the window's own
        // shortcuts, and is not the chat's to close behind it.
        guard !Self.isWindowCovered else { return }
        // the key of an app beside the chat while it is typed in
        guard env.webxdc.shown?.hasFocus != true else { return }
        if isSelecting {
            viewModel.selection.clear()
        } else if viewModel.search.isOpen {
            viewModel.search.close()
        } else if editingMessage != nil || replyingToMessage != nil {
            editingMessage = nil
            replyingToMessage = nil
        } else if viewModel.pendingForward != nil {
            // The forward waiting in the composer, as its cross drops it.
            viewModel.pendingForward = nil
        } else if isInfoPanelOpen {
            chatPane?.closeInfo()
        } else {
            close()
        }
    }

    /// Back (none at the root of the wide window's pane), or in selection
    /// mode the cross that ends it.
    @ViewBuilder
    var headerLeading: some View {
        if isSelecting {
            KitBarButton(systemImage: "xmark", label: String(localized: "Chat.selection.clear", defaultValue: "Clear selection")) {
                viewModel.selection.clear()
            }
            .accessibilityIdentifier("chat.selection.clear")
        } else if !isChatPaneRoot {
            KitBackButton { router.dismissScreen() }
        }
    }

    var selectionTitle: String {
        String(localized: "Chat.selection.count", defaultValue: "\(viewModel.selection.count) selected")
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

// MARK: - Navigation and confirmations
private extension ChatScreen {
    /// "View XML", once the menu that asked for it is down
    func showXML(of message: TackyMessage) {
        Task { @MainActor in
            await Task.yield()
            xmlMessage = message
        }
    }

    /// a shared pin goes for the other side or the whole room too: asked first (anotherim-js pin-entries.ts)
    func confirmUnpinShared(_ unpin: @escaping () -> Void) {
        router.showAlert(.alert, title: ChatPinWords.unpinSharedQuestion(forEveryone: viewModel.pins.sharedIsForEveryone), subtitle: nil) {
            Button(role: .cancel) {} label: {
                Text(String(localized: .globalCancel))
            }
            Button(role: .destructive, action: unpin) {
                Text(String(localized: "ChatsList.actions.unpin", defaultValue: "Unpin"))
            }
        }
    }

    /// The chat's info: the wide window's panel opened or shut, beside the
    /// chat or over its right side, else the modal over the window.
    func showConversationInfo() {
        isInputFocused = false
        if isChatPaneRoot, let chatPane {
            chatPane.toggleInfo()
            return
        }
        if viewModel.isSelfChat, !env.accounts.contains(where: { $0.bareJID == viewModel.owner }) { return }
        router.showModal(chat: viewModel) { [viewModel, env] in
            ChatInfoPage(chat: viewModel, env: env, onMention: mention)
        }
    }

    /// The OMEMO keys: their modal over the window, the info panel (open
    /// or not) left as it is.
    func showEncryptionDetails() {
        let subject: EncryptionPageSubject
        if let room = viewModel.room {
            subject = .room(room)
        } else {
            guard viewModel.supportsOMEMO else { return }
            subject = .contact(owner: viewModel.owner, peer: viewModel.peer)
        }
        isInputFocused = false
        router.showEncryption(subject, env: env, from: nil, isWideWindow: isWideWindow)
    }

    /// The gate's main button: Join, Try again, Verify… or Ask to write.
    func openGate(_ gate: RoomPresentation.Gate, room: RoomViewModel) {
        switch gate.kind {
        case .visitor:
            Task { await room.requestVoice() }

        case .verify:
            room.showCaptcha()

        case .destroyed:
            break

        case .joinFailed, .notJoined:
            rejoin(room)
        }
    }

    /// Back into the room: a refusal that wants a password asks for it
    /// first (§3.2); one over the nick is answered by the gate's own
    /// "Change my nickname…", so Try again tries the same.
    func rejoin(_ room: RoomViewModel) {
        if room.state.joinFailure == .passwordRequired {
            rejoinText = ""
            rejoinPrompt = .passwordRequired
            return
        }
        Task { await room.rejoin() }
    }

    /// Another nickname, kept in the bookmark so the next join uses it too;
    /// a free one offered after a conflict.
    func askNick(_ room: RoomViewModel) {
        let nick = room.state.me.nick.isEmpty ? viewModel.owner.localpart ?? "" : room.state.me.nick
        rejoinText = room.state.joinFailure == .nickConflict ? RoomJoinError.suggestedNick(after: nick) : nick
        rejoinPrompt = .nickConflict
    }

    /// The room the destroy named: joined (bookmarked) and opened.
    func openAltRoom(_ room: RoomViewModel) {
        Task {
            guard let alt = await room.joinAltRoom() else { return }
            router.showChat(in: chatPane, ChatViewModel(appEnv: env, owner: viewModel.owner, peer: alt, isRoom: true))
        }
    }

    private func acceptInvite(_ message: TackyMessage) {
        Task {
            guard let room = await viewModel.acceptInvite(message) else { return }
            router.showChat(in: chatPane, ChatViewModel(appEnv: env, owner: viewModel.owner, peer: room, isRoom: true))
        }
    }

    /// The members (the web's People button), whose Mention lands in the
    /// field here: in the wide window's info panel, else in the modal.
    func showMembers(_ room: RoomViewModel) {
        isInputFocused = false
        if isChatPaneRoot, let chatPane {
            chatPane.showMembers()
            return
        }
        router.showModal(size: .list) { [env] in
            RoomMembersScreen(room: room, onMention: mention)
        }
    }

    /// The forward window (ChatForwardPicker.swift) for `messages`: one chat
    /// picked opens with them over its composer, several get them at once.
    func showForward(_ messages: [TackyMessage]) {
        isInputFocused = false
        router.showModal(size: .list) { [viewModel] in
            ChatForwardPicker(
                owner: viewModel.owner,
                loadTargets: viewModel.forwardTargets,
                isEncrypted: ForwardTargets.carriesEncryption(messages) ? viewModel.forwardTargetEncrypted : nil
            ) { targets, comment in
                if targets.count == 1, let target = targets.first {
                    pendForward(messages, to: target)
                } else {
                    viewModel.forward(messages, to: targets.map(\.jid), comment: comment)
                }
            }
        }
    }

    /// a room's private message under the occupant's new nick, in this one's place
    func followMove(to jid: String) {
        guard let moved = env.heldChatRow?(viewModel.owner, jid) ?? ChatEntry.privateMessage(jid: jid),
              let chat = ChatViewModel(appEnv: env, owner: viewModel.owner, privateChat: moved)
        else { return }
        if chatPane == nil, let replaceChat {
            replaceChat(chat)
        } else {
            router.showChat(in: chatPane, chat)
        }
    }

    /// this same chat on another of the user's accounts
    func sendAs(_ account: BareJID) {
        guard account != viewModel.owner else { return }
        let chat = ChatViewModel(appEnv: env, owner: account, peer: viewModel.peer, isRoom: viewModel.isGroupChat)
        if chatPane == nil, let replaceChat {
            replaceChat(chat)
        } else {
            router.showChat(in: chatPane, chat)
        }
    }

    /// The one chat picked opens, the forward waiting over its composer.
    func pendForward(_ messages: [TackyMessage], to target: ForwardTarget) {
        guard let peer = try? BareJID(chat: target.jid),
              let pending = ChatPendingForward(messages, sourceChat: viewModel.chatJID, author: forwardAuthor)
        else { return }
        let chat = ChatViewModel(appEnv: env, owner: viewModel.owner, peer: peer, isRoom: target.isRoom)
        chat.pendingForward = pending
        router.showChat(in: chatPane, chat)
    }

    /// Who wrote a message, as the forward's bar names them: a forward's
    /// own author, "You", a room's nick, the chat's title.
    func forwardAuthor(_ message: TackyMessage) -> String {
        if !message.forwardAuthor.isEmpty { return message.forwardAuthor }
        if message.isOutgoing { return String(localized: .chatMessageYou) }
        return viewModel.isGroupChat && !message.nick.isEmpty ? message.nick : viewModel.title
    }

    func mention(_ nick: String) {
        viewModel.mention(nick)
        isInputFocused = true
    }

    /// The room's call, started or joined (the header's phone, the banner's
    /// Join). A call libtacky can tell would not be encrypted is refused
    /// until the user says yes (1.3.0-rc9), asked here.
    func callInRoom(_ room: RoomViewModel, join: Bool) {
        Task {
            let started = join ? await room.joinCall(video: false) : await room.startCall(video: false)
            if started {
                showGroupCall()
                return
            }
            guard room.clearCallAsk != nil else { return }
            askCallWithoutEncryption(
                onYes: {
                    Task {
                        if await room.callWithoutEncryption() { showGroupCall() }
                    }
                },
                onNo: { room.clearCallAsk = nil }
            )
        }
    }

    /// The call a `call_invite` row points at, joined: its screen opens once the join went out; refused as one that
    /// could not be encrypted, the model asks through `clearJoinAsk`.
    func joinCall(from message: TackyMessage, video: Bool) {
        Task {
            if await viewModel.joinFromInvite(message, video: video) { showCall(for: message) }
        }
    }

    /// "Call without encryption?" for a join from an invite (`clearJoinAsk`).
    func askClearJoin() {
        guard viewModel.clearJoinAsk != nil else { return }
        askCallWithoutEncryption(
            onYes: {
                Task {
                    if let message = await viewModel.joinCallWithoutEncryption() { showCall(for: message) }
                }
            },
            onNo: { viewModel.clearJoinAsk = nil }
        )
    }

    func askCallWithoutEncryption(onYes: @escaping @MainActor () -> Void, onNo: @escaping @MainActor () -> Void) {
        router.showAlert(.alert, title: GroupCallClear.askTitle, subtitle: GroupCallClear.askMessage) {
            Button(role: .cancel, action: onNo) {
                Text(String(localized: .globalCancel))
            }
            Button(action: onYes) {
                Text(GroupCallClear.askConfirm)
            }
        }
    }

    /// the call screen of a call joined from its invite: a voice channel's own, else the group call
    func showCall(for message: TackyMessage) {
        if let invite = message.callInvite, invite.voice { showVoiceCall(channel: invite.room) } else { showGroupCall() }
    }

    /// A voice channel's call, joined from its invite (libtacky 1.3).
    func showVoiceCall(channel: String) {
        let owner = viewModel.owner
        router.showScreen(.fullScreenCover) { [env] _ in
            Muc2VoiceCallScreen(env: env, owner: owner, channel: channel, title: env.muc2Voice.info(owner, channel)?.name ?? channel)
        }
    }

    private var cardActions: ChatCardActions {
        var actions = ChatCardActions.chat(router: router, chatPane: chatPane, env: env, owner: viewModel.owner)
        actions.openApp = { card, message, path in openApp(card, message, path) }
        return actions
    }

    /// Nothing opens where nothing may be written: an app sends by itself.
    private func openApp(_ card: WebxdcCard, _ message: TackyMessage, _ path: String) {
        if let refusal = viewModel.appRefusal {
            router.showStatusToast(.warning(title: refusal))
            return
        }
        if !docksApps { isInputFocused = false }
        let name = message.nick.isEmpty ? viewModel.title : message.nick
        let sender = message.isOutgoing
            ? String(localized: "Webxdc.sentByYou", defaultValue: "Sent by you") : String(localized: "Webxdc.from", defaultValue: "from \(name)")
        let doors = WebxdcDoors(
            // the app may be back over another chat by then: its own comes forward and takes it
            toChat: { [env, place = card.place] text, file in
                env.webxdc.send(text, file, to: place)
                let chat = WebxdcRules.chatKey(place.chat)
                env.noticeTaps.receive(thread: AppPushThread.identifier(account: place.account, chat: chat, isPrivate: chat.contains("/")))
                return true
            },
            openLink: { [env] url in
                if url.scheme?.lowercased() == "xmpp" {
                    env.links.receive(text: url.absoluteString)
                } else {
                    UIApplication.shared.open(url)
                }
            }
        )
        Task {
            do {
                try await env.webxdc.open(card, path: path, sender: sender, doors: doors)
            } catch {
                router.showStatusToast(.warning(title: WebxdcHost.words(error)))
            }
        }
    }

    func takeParcel() {
        guard isOnTop, let parcel = env.webxdc.takeParcel(account: viewModel.owner.rawValue, chat: viewModel.chatJID) else { return }
        guard viewModel.takeFromApp(
            parcel.text, parcel.file, allowsFiles: env.attachmentSettings.accessFromFiles, limit: Self.attachmentLimit
        ) else {
            router.showStatusToast(.warning(title: viewModel.appRefusal ?? String(localized: "Webxdc.toChat.refused", defaultValue: "The file could not be added")))
            return
        }
    }

    func showGroupCall() {
        guard let room = viewModel.room else { return }
        router.showScreen(.fullScreenCover) { _ in
            GroupCallScreen(room: room)
        }
    }

    func showMemberCard(_ nick: String) {
        guard let room = viewModel.room else { return }
        router.showModal {
            RoomMemberCard(room: room, nick: nick, onMention: { mention($0) })
        }
    }

    /// A person's card from the seen list in our message's menu (room-views.ts `readerItems`): by the nick while
    /// they are in, else by the real JID, else by the nick the card says is gone.
    func openReader(_ reader: ChatRoomReader) {
        guard let room = viewModel.room else { return }
        isInputFocused = false
        let present = !reader.nick.isEmpty && room.memberRows.contains { $0.occupant?.nick == reader.nick }
        let card = ChatSeenList.card(for: reader, present: present)
        router.showModal {
            RoomMemberCard(room: room, nick: card.nick, memberJID: card.memberJID, onMention: { mention($0) })
        }
    }

    /// a message's files: one file's acts by the state its bubble last showed, several files only Save all
    func fileEntries(_ message: TackyMessage) -> [KitMenuEntry] {
        guard !message.retracted else { return [] }
        let service = { try? env.attachmentService() }
        let owner = viewModel.owner
        let chat = viewModel.peer
        let hub = viewModel.attachmentStates
        return ChatAttachmentActions.entries(message.attachments, state: { hub.state(of: $0.url) }, items: { attachment, state in
            ChatAttachmentActions.items(
                attachment,
                state: state,
                open: nil,
                fetch: { Task { await service()?.fetch(attachment, account: owner, chat: chat, automatic: false) } },
                cancel: { Task { await service()?.cancel(attachment, account: owner) } },
                save: { file in saveFile(file, attachment) },
                share: { file in
                    Task { @MainActor in
                        await Task.yield()
                        shareFile = AttachmentFileItem(url: file)
                    }
                },
                remove: { Task { await service()?.remove(attachment, account: owner) } }
            )
        }, saveAll: saveAll)
    }

    /// Save all from the message menu: the files not here yet are fetched first, their bubbles showing the progress,
    /// then all that came are saved at once (`AttachmentSaver.saveAll`); those that did not come are named
    func saveAll(_ files: [TackyAttachment]) {
        guard let service = try? env.attachmentService() else { return }
        let owner = viewModel.owner
        let chat = viewModel.peer
        Task { @MainActor in
            await withTaskGroup(of: Void.self) { group in
                for file in files {
                    group.addTask { await service.fetch(file, account: owner, chat: chat, automatic: false) }
                }
            }
            var ready: [AttachmentSaver.Saved] = []
            var missing: [String] = []
            for file in files {
                if case .loaded(let url, _) = await service.state(of: file, account: owner) {
                    ready.append(.init(url: url, name: file.name, isMedia: file.isImage || file.isVideo, isVideo: file.isVideo))
                } else {
                    missing.append(AttachmentNaming.displayName(for: file))
                }
            }
            do {
                let saved = ready.isEmpty ? nil : try await AttachmentSaver.saveAll(ready)
                if !missing.isEmpty {
                    let names = missing.formatted(.list(type: .and))
                    router.showStatusToast(.warning(title: String(localized: "Chat.Attachments.notDownloaded", defaultValue: "Could not download \(names)")))
                } else if let saved {
                    router.showStatusToast(.normal(iconName: "checkmark", title: saved))
                }
            } catch {
                router.showStatusToast(.warning(title: error.localizedDescription))
            }
        }
    }

    /// Save from the message menu: Photos on the phone, a folder on the mac (`AttachmentSaver`)
    func saveFile(_ file: URL, _ attachment: TackyAttachment) {
        Task { @MainActor in
            do {
                guard let saved = try await AttachmentSaver.save(file, name: attachment.name, isVideo: attachment.isVideo) else { return }
                router.showStatusToast(.normal(iconName: "checkmark", title: saved))
            } catch {
                router.showStatusToast(.warning(title: error.localizedDescription))
            }
        }
    }

    /// A room member's `@nick` the sender's app sent as words only, marked
    /// as a mention (`RoomMentions.mentions`).
    func withNickMentions(_ container: ChatMessageContainerItem) -> ChatMessageContainerItem {
        let mentions = viewModel.nickMentions(in: container.message.body)
        guard !mentions.isEmpty else { return container }
        var config = container.config
        config.nickMentions = mentions
        return ChatMessageContainerItem(message: container.message, config: config)
    }

    /// A link in a bubble's words: a mention opens the person, an `xmpp:`
    /// address goes to the app's own links, the rest to the system.
    func openBodyLink(_ url: URL) -> OpenURLAction.Result {
        switch viewModel.linkTarget(url) {
        case .member(let nick):
            showMemberCard(nick)

        case .memberAddress(let address):
            guard let room = viewModel.room else { break }
            let member = room.state.mentionCandidates.first { $0.jid == address }
            router.showModal {
                RoomMemberCard(room: room, nick: member?.isPresent == true ? member?.nick ?? "" : "", memberJID: address, onMention: { mention($0) })
            }

        case .contact(let jid):
            openMentioned(jid)

        case .xmpp(let link):
            env.links.receive(text: link)

        case .hidden(let address):
            askHiddenLink(address)

        case .system:
            return .systemAction

        case .nothing:
            break
        }
        return .handled
    }

    /// The page of someone the account has; it asks their server for their card, so any other address goes the
    /// links' way, which asks first.
    private func openMentioned(_ jid: BareJID) {
        guard let runtime = try? env.xmppRuntime() else { return }
        Task { @MainActor in
            let found = await XMPPLinkOwner.find(jid, among: [viewModel.owner], authority: nil, runtime: runtime)
            guard found?.knows == true else {
                let address = jid.rawValue.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? jid.rawValue
                env.links.receive(text: "xmpp://\(viewModel.owner.rawValue)/\(address)")
                return
            }
            let page = { ContactInfoScreen(viewModel: .init(appEnv: env, owner: viewModel.owner, peerJID: jid)) }
            if chatPane == nil {
                router.showModal(chat: viewModel) { page() }
            } else {
                router.showScreen(.push) { _ in page() }
            }
        }
    }

    /// A hidden link says where it goes before it opens (libtacky spans-0 §5).
    func askHiddenLink(_ address: URL) {
        router.showAlert(.alert, title: String(localized: "Chat.link.open.title", defaultValue: "Open link?"), subtitle: address.absoluteString) {
            Button(role: .cancel) {} label: {
                Text(String(localized: .globalCancel))
            }
            Button {
                if address.scheme?.lowercased() == "xmpp" {
                    env.links.receive(text: address.absoluteString)
                } else {
                    UIApplication.shared.open(address)
                }
            } label: {
                Text(String(localized: "Chat.link.open", defaultValue: "Open"))
            }
        }
    }

    /// Leaving is confirmed; the owner is told when the room would lose its last one (§3.2).
    func confirmLeave(_ room: RoomViewModel) {
        let lastOwner = RoomOwnership.isLastOwner(viewModel.owner.rawValue, members: room.state.members)
        router.showAlert(
            .alert,
            title: String(localized: "Rooms.leave", defaultValue: "Leave group"),
            subtitle: lastOwner
                ? String(localized: "Rooms.leave.lastOwner", defaultValue: "You’re the only owner. Name another first, or nobody can manage the group")
                : String(localized: "Rooms.leave.message", defaultValue: "Its history stays on this device")
        ) {
            Button(role: .cancel) {} label: {
                Text(String(localized: .globalCancel))
            }
            Button(role: .destructive) {
                Task { await room.leave() }
            } label: {
                Text(String(localized: "Rooms.leave", defaultValue: "Leave group"))
            }
        }
    }

    /// C4: a delete is confirmed, and says how far it goes: for everyone (a
    /// retraction of our own rows, or another's message in a room we
    /// moderate) or for us (`message delete`, any row, the others keep it),
    /// one question for both as anotherim-js's Delete… asks. Several picked
    /// messages get the choices all of them allow, and the one chosen ends
    /// the selection.
    func confirmDelete(_ messages: [TackyMessage]) {
        let moderated = messages.count == 1 ? messages.first.flatMap { viewModel.canModerate($0) ? $0 : nil } : nil
        let canRetract = moderated != nil || (!messages.isEmpty && messages.allSatisfy(viewModel.canRetract))
        let canDeleteForMe = !messages.isEmpty && messages.allSatisfy(viewModel.canDeleteForMe)
        let several = messages.count > 1
        router.showAlert(
            .confirmationDialog,
            title: String(localized: "Chat.message.actions.delete", defaultValue: "Delete"),
            subtitle: ChatSelectionActions.deleteSubtitle(several: several, canRetract: canRetract)
        ) {
            // For me first and plain, for everyone below it in red: a
            // mis-tap should not be the one that reaches everyone.
            if canDeleteForMe {
                Button {
                    viewModel.selection.clear()
                    viewModel.deleteForMe(messages)
                } label: {
                    Text(String(localized: "Chat.message.actions.deleteForMe", defaultValue: "Delete for Me"))
                }
            }
            if canRetract {
                Button(role: .destructive) {
                    viewModel.selection.clear()
                    if let moderated {
                        viewModel.moderate(moderated, reason: nil)
                    } else {
                        messages.forEach(viewModel.retract)
                    }
                } label: {
                    Text(String(localized: "Chat.message.actions.deleteForEveryone", defaultValue: "Delete for Everyone"))
                }
            }
            Button(role: .cancel) {} label: {
                Text(String(localized: .globalCancel))
            }
        }
    }

    /// Unpin from the message menu: every pin ours to take away at once, the shared one asked about first
    /// (anotherim-js pinned-bar.ts `unpinChoice`)
    func unpin(_ message: TackyMessage) {
        let menu = viewModel.pinMenu(message)
        let shared = menu.shared && menu.canShare
        let pins = viewModel.pins
        let unpin = {
            if menu.mine { pins.unpin(message) }
            if shared { pins.unpinShared(message) }
        }
        if shared { confirmUnpinShared(unpin) } else { unpin() }
    }

    /// Copy image: the picture of a message of one, fetched first when it is not here yet (anotherim-js
    /// `copyImageOf`). Decoded off the main thread, the side held to 8192: a photo comes whole, a panorama smaller
    func copyImage(_ message: TackyMessage) {
        guard let file = ChatMessageCopy(message).image, let service = try? env.attachmentService() else { return }
        let owner = viewModel.owner
        let chat = viewModel.peer
        Task { @MainActor in
            await service.fetch(file, account: owner, chat: chat, automatic: false)
            guard case .loaded(let url, _) = await service.state(of: file, account: owner),
                  let image = await PeerImageDecoder.image(at: url, maxPixelSize: 8192, limit: .picture)
            else {
                router.showStatusToast(.warning(title: String(localized: "Chat.message.copyFailed", defaultValue: "Could not copy")))
                return
            }
            UIPasteboard.general.image = image
        }
    }

    /// A row OMEMO could not wrap goes out readable by the server only after a yes.
    func confirmSendUnencrypted(_ message: TackyMessage) {
        router.showAlert(
            .alert,
            title: String(localized: "Chat.message.plaintext.title", defaultValue: "Send Without Encryption?"),
            subtitle: String(localized: "Chat.message.plaintext.message", defaultValue: "The message will not be end-to-end encrypted. Servers on its way can read it")
        ) {
            Button(role: .cancel) {} label: {
                Text(String(localized: .globalCancel))
            }
            Button(role: .destructive) {
                viewModel.sendUnencrypted(message)
            } label: {
                Text(String(localized: "Chat.message.plaintext.send", defaultValue: "Send Unencrypted"))
            }
        }
    }

    /// Report… a message's author (`ReportRequest.message`): in a group the
    /// occupant under the message's occupant id, not whoever holds its nick now.
    func report(_ message: TackyMessage) {
        let room = viewModel.room
        reportRequest = .message(
            message,
            chat: viewModel.peer,
            chatName: viewModel.title,
            account: viewModel.owner,
            isRoom: viewModel.isGroupChat,
            author: ReportRequest.author(of: message, occupants: room?.state.occupants ?? [:]) { room?.authors.realJID(forNick: $0) }
        )
    }

    func confirmClearHistory() {
        router.showAlert(.alert, title: ClearHistory.question, subtitle: ClearHistory.message(keeps: viewModel.keepsClearedHistory)) {
            Button(role: .cancel) {} label: {
                Text(String(localized: .globalCancel))
            }
            Button(role: .destructive) {
                Task { await viewModel.clearHistory() }
            } label: {
                Text(ClearHistory.confirm)
            }
        }
    }

    func confirmBlock() {
        Task {
            blockQuestion = BlockQuestion(
                kind: viewModel.isPrivateInRoom ? .privateChat : .contact, name: viewModel.title,
                report: viewModel.isPrivateInRoom ? nil : await reportTarget()
            ) { [viewModel] in
                await viewModel.block()
            }
        }
    }

    /// Declined at once, unless it is a stranger's and the server takes reports: then asked with the tick.
    func decline() async {
        guard viewModel.contactRequest.gateway == nil, await viewModel.isStranger(), let target = await reportTarget() else {
            await viewModel.contactRequest.decline()
            return
        }
        blockQuestion = BlockQuestion(kind: .decline, name: viewModel.title, report: target) { [viewModel] in
            await viewModel.contactRequest.decline()
        }
    }

    private func reportTarget() async -> ReportTarget? {
        await env.reportTarget(viewModel.peer, name: viewModel.title, account: viewModel.owner, messages: viewModel.messages)
    }
}

// MARK: - A secret chat
private extension ChatScreen {
    func secretMenu(_ secret: SecretSession) -> [KitMenuEntry] {
        var entries: [KitMenuEntry] = [
            .item(KitMenuItem(id: "info", title: String(localized: .contactInfoTitle), systemImage: "person.crop.circle", action: showConversationInfo)),
            // no search: libtacky keeps a secret chat out of its index
            pinItem
        ]
        entries += notifyItems
        entries.append(.separator("secret"))
        if secret.takesWords {
            entries.append(.item(KitMenuItem(id: "secret.verify", title: SecretWords.verify, systemImage: "checkmark.shield") { secretAct(.verify) }))
        }
        switch secret.phase {
        case .awaiting, .encrypted, .keyChanged:
            entries.append(.item(KitMenuItem(id: "secret.end", title: SecretWords.end, systemImage: "lock.open") { confirmSecret(.end) }))

        case .requested, .plaintext, .finished:
            break
        }
        entries.append(.item(KitMenuItem(id: "secret.delete", title: SecretWords.delete, systemImage: "trash", role: .destructive) { confirmSecret(.delete) }))
        return entries
    }

    func confirmSecret(_ act: SecretChatAct) {
        isInputFocused = false
        if act == .end {
            router.confirmSecretEnd(name: viewModel.title) { secretAct(.end) }
        } else {
            router.confirmSecretDelete(keepsHistory: viewModel.keepsClearedHistory) { secretAct(.delete) }
        }
    }

    func secretAct(_ act: SecretChatAct) {
        if act == .verify {
            isInputFocused = false
            showsSecretVerify = true
            return
        }
        let (owner, jid) = (viewModel.owner.rawValue, viewModel.chatJID)
        Task {
            do {
                let api = try env.api()
                switch act {
                case .accept: try await api.otrAccept(owner, jid: jid)
                case .decline: try await api.otrDecline(owner, jid: jid)
                case .cancel, .end: try await api.otrEnd(owner, jid: jid)
                case .restart: _ = try await api.otrStart(owner, jid: jid)
                case .delete: try await api.otrForget(owner, jid: jid)
                case .verify: break
                }
            } catch {
                router.showStatusToast(.warning(title: SecretWords.error(error)))
            }
        }
    }
}

// MARK: - The window's cover
extension ChatScreen {
    /// A sheet, a modal or the call over the key window: a key the cover
    /// does not take itself is not the chat's to act on behind it (Esc,
    /// and `MainScreen`'s Next and Previous Chat).
    static var isWindowCovered: Bool {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)?
            .rootViewController?
            .presentedViewController != nil
    }
}
