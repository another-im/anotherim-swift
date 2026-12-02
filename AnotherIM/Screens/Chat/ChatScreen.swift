// The page's extensions read its private @State and helpers; splitting them over
// files would make all of that module-internal for the sake of a line count.
// swiftlint:disable file_length

import SwiftfulRouting
import SwiftUI
import UIKit

/// The chat page: the history list (`ScrollEngineListView` over the view
/// model's rows), the composer or the blocked gate, the header with the
/// call buttons and the menu (mute, pin, block, contact), the jump-to-latest
/// button, the older-page pill, the sheets (reactions, history), and the
/// modals (`SharedModal`: the chat's info, the members, the forward).
struct ChatScreen: View {
    @Environment(\.router) private var router
    @Environment(\.chatPane) private var chatPane
    @Environment(\.isChatPaneRoot) private var isChatPaneRoot
    @Environment(\.isChatPaneCovered) private var isChatPaneCovered
    @Environment(\.isWideWindow) private var isWideWindow
    @EnvironmentObject private var env: AppEnvironment
    @StateObject private var viewModel: ChatViewModel
    /// Tells a page pushed over the screen from the screen going (ChatScreenHold.swift).
    @StateObject private var hold: ChatScreenHold
    /// Whether the composer has the keyboard. Plain state, not a
    /// FocusState: the composer on a Mac or an iPad is a UIKit view
    /// (ChatComposerField), which SwiftUI's focus does not reach, and a
    /// FocusState no SwiftUI field is bound to stays false.
    @State private var isInputFocused = false
    /// On top: no page pushed over it in the pane (Esc is that page's).
    @State private var isOnTop = false
    @State private var hasAppeared = false

    @State private var inputHeight: CGFloat = 0
    /// The padlock's "Not encrypted" picked: asked before it is put in force.
    @State private var confirmingEncryptionOff = false
    @State private var securityStatusHeight: CGFloat = 0
    @State private var scrollCommand: ScrollEngineScrollCommand<ChatScreenItem.ID> = .none
    @State private var scrollCommandToken: UInt64 = 0
    @State private var isAtBottom = true
    @State private var isDropTargeted = false
    @State private var editingMessage: TackyMessage?
    @State private var replyingToMessage: TackyMessage?
    @State private var reactionPickerMessage: TackyMessage?
    @State private var historyMessage: TackyMessage?
    @State private var xmlMessage: TackyMessage?
    @State private var moderatingMessage: TackyMessage?
    @State private var moderationReason = ""
    @State private var rejoinPrompt: RoomJoinError?
    /// Report…'s sheet, from the menu, a message or the gate (ReportSheet.swift).
    @State private var reportRequest: ReportRequest?
    /// Decline's question: decline alone, or decline and report them.
    @State private var confirmingDecline = false
    /// A room's channel: what of it reaches us (Muc2ChannelNotify.swift).
    @State private var showsChannelNotify = false
    /// Settings › Interface's "Format text" (`MessageStyling`), read here so
    /// the list measures every row again when it is turned over.
    @AppStorage(MessageStyling.defaultsKey) private var stylingOn = true
    @State private var rejoinText = ""

    /// the most files the composer's tray holds
    static let attachmentLimit = 8

    init(viewModel: ChatViewModel) {
        _viewModel = StateObject(wrappedValue: viewModel)
        _hold = StateObject(wrappedValue: ChatScreenHold(chat: viewModel))
    }

    var body: some View {
        roomPresentation(chatBody)
    }

    private var chatBody: some View {
        // the list sits behind and under the keyboard at one size: a keyboard moving takes it as an
        // inset (ScrollEngineController.keyboardOverlap), the composer alone rides on the keyboard
        Color.clear
        .safeAreaInset(edge: .bottom, spacing: 0) {
            composer
        }
        .background {
            ScrollEngineListView(
                items: viewModel.markedItems,
                cellContent: cellContent,
                isLoadingOlder: viewModel.isLoadingOlder,
                // On top of the device's own safe area, which the collection
                // view adds itself (it ignores SwiftUI's): the bar and its
                // banners, the composer.
                contentInsets: .init(
                    top: SharedStyle.TopBar.barHeight + securityStatusHeight,
                    left: 0,
                    bottom: inputHeight + SharedStyle.Composer.gapAbove,
                    right: 0
                ),
                scrollCommand: scrollCommand,
                scrollCommandToken: scrollCommandToken,
                // "Format text" turned over: every styled row is another height.
                measureToken: stylingOn ? 1 : 0,
                onReachedTop: viewModel.loadOlder,
                onIsAtBottomChanged: { atBottom in
                    isAtBottom = atBottom
                    viewModel.setAtBottom(atBottom)
                },
                readerPlace: viewModel.readerPlace,
                onReaderPlaceChanged: { viewModel.readerPlace = $0 },
                onRowsShown: viewModel.rowsShown
            )
            .ignoresSafeArea(edges: [.top, .bottom])
        }
        .gradientBackground()
        .overlay(alignment: .top) {
            historyPill
                .padding(.top, SharedStyle.TopBar.barHeight + securityStatusHeight + SharedStyle.Space.x8)
        }
        .overlay(alignment: .bottomTrailing) {
            jumpButtons
        }
        .overlay(alignment: .bottom) {
            mentionOverlay
        }
        .background {
            escapeKey
        }
        .sharedTopBar(
            background: .material(.ultraThinMaterial),
            leading: {
                if !viewModel.search.isOpen {
                    headerLeading
                }
            },
            identity: {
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
            expandable: { _ in
                topSurface
            }
        )
        .overlay {
            if viewModel.isInitialLoading && viewModel.items.isEmpty {
                ProgressView()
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
        .animation(.spring(response: 0.32, dampingFraction: 0.9), value: showsTopSurface)
        .onChange(of: showsTopSurface) { _, isVisible in
            guard !isVisible else { return }
            securityStatusHeight = 0
        }
        .onChange(of: viewModel.scrollRequest) { _, request in
            guard let request else { return }
            scrollCommand = .scrollToItem(id: request.id, position: request.position, animated: request.animated)
            scrollCommandToken &+= 1
        }
        .onChange(of: isChatPaneRoot ? chatPane?.latestRequests : nil) { _, request in
            if request != nil { jumpToLatest() }
        }
        // ⌘F: from inside the chat, or with no list beside it, this chat's search
        .focusedValue(\.chatSearchOpener, ChatSearchOpener(open: viewModel.search.open))
        .focusedSceneValue(\.chatSearchOpener, isWideWindow ? nil : ChatSearchOpener(open: viewModel.search.open))
        .confirmationDialog(
            String(localized: "Chat.request.declineTitle", defaultValue: "Decline the contact request?"),
            isPresented: $confirmingDecline, titleVisibility: .visible
        ) {
            Button(String(localized: "Chat.request.decline", defaultValue: "Decline"), role: .destructive) {
                Task { await viewModel.contactRequest.decline() }
            }
            if ReportTarget.isReportable(viewModel.peer, account: viewModel.owner) {
                Button(String(localized: "Chat.request.declineReport", defaultValue: "Decline and Report…"), role: .destructive) {
                    Task { await viewModel.contactRequest.decline() }
                    reportChat()
                }
            }
        }
        .sheet(isPresented: $showsChannelNotify) {
            if let room = channelNotifyRoom {
                Muc2ChannelNotifySheet(
                    api: try? env.api(), owner: viewModel.owner, room: room, channel: RoomAddress.room(viewModel.chatJID),
                    roomHasDefaults: env.muc2.room(viewModel.owner, room)?.features?.contains(Muc2ChannelNotifySheet.defaultsFeature) == true
                )
            }
        }
        .onChange(of: viewModel.lastError) { _, error in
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
        .sheet(item: $reactionPickerMessage) { message in
            ChatReactionPicker(
                preferences: EmojiPreferences.for(environment: env),
                selectedReactions: Set(message.reactions.filter { $0.value.mine }.map(\.key)),
                onSelect: { reaction in
                    viewModel.react(reaction, on: message)
                }
            )
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        }
        .sheet(item: $historyMessage) { message in
            MessageHistorySheet(load: { try await viewModel.revisions(of: message) })
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(item: $xmlMessage) { message in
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
    /// toasts, the CAPTCHA and occupant sheets, the rejoin and moderation
    /// prompts. Apart from the page's own chain, so neither grows too long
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
            .sheet(isPresented: captchaBinding) {
                if let room = viewModel.room, let challenge = room.captcha {
                    RoomCaptchaSheet(challenge: challenge, onAnswer: { values in
                        Task { await room.answerCaptcha(values) }
                    }, onCancel: {
                        Task { await room.cancelCaptcha() }
                    })
                }
            }
            .reportSheet($reportRequest)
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
            .alert(
                String(localized: "Rooms.message.moderate", defaultValue: "Delete for everyone"),
                isPresented: Binding(get: { moderatingMessage != nil }, set: { if !$0 { moderatingMessage = nil } })
            ) {
                TextField(String(localized: "Rooms.reason.placeholder", defaultValue: "Reason (optional)"), text: $moderationReason)
                Button(.globalCancel, role: .cancel) {
                    moderationReason = ""
                }
                Button(String(localized: "Rooms.message.moderate", defaultValue: "Delete for everyone"), role: .destructive) {
                    if let message = moderatingMessage {
                        viewModel.moderate(message, reason: moderationReason)
                    }
                    moderationReason = ""
                }
            } message: {
                Text(String(localized: "Rooms.message.moderate.message", defaultValue: "The message will be removed for everyone in the group"))
            }
    }
}

// MARK: - Rows
private extension ChatScreen {
    @ViewBuilder
    func cellContent(_ item: ChatScreenItem) -> some View {
        switch item {
        case .message(let container):
            let message = container.message
            ChatScreenViewMessage(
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
                allowsPlaintextFallback: viewModel.allowsPlaintextFallback(message),
                replyAuthor: viewModel.replyAuthorName(for: message),
                onRetry: {
                    viewModel.retry(message)
                },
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
                onMoreReactions: {
                    Task { @MainActor in
                        await Task.yield()
                        reactionPickerMessage = message
                    }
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
                onPlaintextFallback: {
                    confirmSendUnencrypted(message)
                },
                onCopy: {
                    viewModel.copyBody(message)
                },
                authors: viewModel.room?.authors ?? RoomAuthorsModel.none,
                isGroupChat: viewModel.isGroupChat,
                canModerate: viewModel.canModerate(message),
                canDeleteForMe: viewModel.canDeleteForMe(message),
                canMessagePrivately: viewModel.room?.authors.realJID(forNick: message.nick) != nil,
                onMention: {
                    viewModel.mention(message.nick)
                    isInputFocused = true
                },
                reactorName: viewModel.reactorName,
                onMessagePrivately: {
                    if let jid = viewModel.room?.authors.realJID(forNick: message.nick) {
                        openPrivateChat(jid)
                    }
                },
                onModerate: {
                    moderatingMessage = message
                },
                onOpenAuthor: {
                    guard viewModel.isGroupChat, !message.nick.isEmpty else { return }
                    showMemberCard(message.nick)
                },
                onOpenLink: openBodyLink,
                onShowReaders: { showReaders(container.config.readBy) },
                onAcceptInvite: {
                    viewModel.acceptInvite(message)
                },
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
                pins: pinMenu(message),
                onPin: { shared in shared ? viewModel.pins.pinShared(message) : viewModel.pins.pin(message) },
                onUnpin: { shared in shared ? confirmUnpinShared { viewModel.pins.unpinShared(message) } : viewModel.pins.unpin(message) },
                onToggleSelection: {
                    isInputFocused = false
                    viewModel.selection.toggle(message)
                },
                canReport: ReportRequest.offers(message, chat: viewModel.peer, account: viewModel.owner, isRoom: viewModel.isGroupChat),
                onReport: {
                    report(message)
                },
                replyTarget: viewModel.replyTarget(for: message)
            )
            // A cell's hosting configuration starts from an environment of its own.
            .environment(\.chatCardActions, .chat(router: router, chatPane: chatPane, env: env, owner: viewModel.owner))
            .environment(\.attachmentStates, viewModel.attachmentStates)
            .environment(\.chatAudio, viewModel.audio)
            .environment(\.chatForGoto, viewModel)

        case .unreadableRun(let run):
            ChatScreenRowViewUnreadableRun(run: run)
                // messages this device cannot read on screen: the account's other devices are asked for this chat first
                .onAppear { env.historySync.askChat(viewModel.owner, chat: viewModel.chatJID) }

        case .notice(let notice):
            let pinned = ChatPinsModel.pinnedTimestamp(of: notice.message)
            ChatScreenRowViewNotice(
                notice: notice, peerName: viewModel.title,
                onTap: pinned > 0 ? { viewModel.goto(timestamp: pinned) } : nil
            )

        case .daySeparator(let separator):
            ChatScreenRowViewDateSeparator(separator: separator)

        case .newMessages:
            ChatScreenRowViewDateSeparator(title: String(localized: "Chat.newMessages", defaultValue: "New messages"))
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
                RoomComposerGate(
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
                        attachmentLimit: Self.attachmentLimit,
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
                        onCancelForwarding: { viewModel.pendingForward = nil },
                        onDropFiles: takeDropped
                    )
                    .environment(\.composerLinkPreviews, viewModel.linkPreviews)
                }
            }
        }
        .padding(.horizontal, SharedStyle.Space.x16)
        .padding(.vertical, viewModel.search.isOpen && !isSelecting ? 0 : SharedStyle.Composer.barPadding)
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
            inputHeight = newHeight
        }
        // a pull down that starts on the composer puts the keyboard away too, not only one on the list
        .simultaneousGesture(
            DragGesture(minimumDistance: SharedStyle.Space.x12)
                .onEnded { drag in
                    guard isInputFocused, drag.translation.height > abs(drag.translation.width),
                          drag.predictedEndTranslation.height > inputHeight
                    else { return }
                    isInputFocused = false
                }
        )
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
            askFirst: env.privacySettings.isOn(.contactsFirst),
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
    /// `.tools`): a room's people, one call button whose menu says audio or
    /// video, and the menu, after the padlock (`#lockButton`) on every
    /// device (the user, 2026-11-10: on the iPhone too, "exactly like in
    /// anotherim-js"): a tap opens the OMEMO keys, a long press or a right
    /// click chooses the encryption, turning it off only once confirmed
    /// (`#lockSelector`, `#disableEncryption`). The wide window adds the
    /// info panel's switch, Telegram for macOS's.
    var headerTrailing: some View {
        HStack(spacing: isWideWindow ? 0 : SharedStyle.Space.x4) {
            if let padlock = headerPadlock {
                Button(action: showEncryptionDetails) {
                    SharedTopBarButtonLabel(image: Image(systemName: padlock.systemImage), tint: padlock.tint)
                }
                .buttonStyle(.plain)
                .contextMenu { encryptionChoice }
                .accessibilityLabel(padlock.label)
                .accessibilityHint(String(localized: "Chat.lock.hint", defaultValue: "Opens the OMEMO keys; hold to choose the encryption"))
                .accessibilityIdentifier("chat.header.lock")
                .confirmationDialog(
                    String(localized: "Chat.lock.off.title", defaultValue: "Disable encryption?"),
                    isPresented: $confirmingEncryptionOff,
                    titleVisibility: .visible
                ) {
                    Button(String(localized: "Chat.lock.off.confirm", defaultValue: "Disable encryption"), role: .destructive) {
                        if viewModel.encryptionSwitch == true { viewModel.toggleEncryption() }
                    }
                } message: {
                    Text(String(
                        localized: "Chat.lock.off.message",
                        defaultValue: "Messages here will be sent without end-to-end encryption, readable by the servers they pass through. You can turn encryption back on from the padlock at any time"
                    ))
                }
            }
            if let room = viewModel.room {
                SharedTopBarButton(image: Image(systemName: "person.2")) {
                    showMembers(room)
                }
                .accessibilityLabel(String(localized: "Rooms.members.title", defaultValue: "Members"))
            }
            if let room = viewModel.room, room.isOnline, room.state.me.isPresent, !room.state.call.joined {
                SharedTopBarButton(image: Image(systemName: "phone")) {
                    callInRoom(room, join: room.state.call.active)
                }
                .accessibilityLabel(String(localized: "Rooms.call.start", defaultValue: "Group call"))
            }
            if viewModel.canCall {
                // One button and a menu, on the desktop as on a phone
                // (anotherim-js `#callButtons`, the user, 2026-10-12).
                Menu {
                    Button(String(localized: .contactInfoActionAudioCall), systemImage: "phone") {
                        viewModel.startCall(video: false)
                    }
                    Button(String(localized: .contactInfoActionVideoCall), systemImage: "video") {
                        viewModel.startCall(video: true)
                    }
                } label: {
                    SharedTopBarButtonLabel(image: Image(systemName: "phone"))
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Chat.call", defaultValue: "Call"))
                .accessibilityIdentifier("chat.header.call")
            }
            if isWideWindow {
                SharedTopBarButton(image: Image(systemName: "sidebar.right"), isOn: isInfoPanelOpen) {
                    showConversationInfo()
                }
                .accessibilityLabel(String(localized: "Chat.info.toggle", defaultValue: "Info"))
                .accessibilityAddTraits(isInfoPanelOpen ? .isSelected : [])
                .accessibilityIdentifier("chat.header.infoPanel")
            }
            Menu {
                headerMenu
            } label: {
                SharedTopBarButtonLabel(image: Image(systemName: "ellipsis"))
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "Chat.menu", defaultValue: "More"))
            .accessibilityIdentifier("chat.header.menu")
        }
    }

    /// The picture, the name and the line under it, as one button to the
    /// chat's info; in selection mode the count alone.
    @ViewBuilder
    var headerIdentity: some View {
        if isSelecting {
            Text(selectionTitle)
                .font(SharedStyle.Fonts.screenTitle)
                .foregroundStyle(SharedStyle.Colors.Text.main)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            ChatHeaderIdentity(
                name: viewModel.title,
                address: viewModel.entry?.strangerAddress.flatMap { $0 == viewModel.title ? nil : $0 },
                line: headerLine,
                infoLabel: viewModel.room != nil
                    ? String(localized: "Rooms.info.title", defaultValue: "Group info")
                    : String(localized: .contactInfoTitle),
                action: showConversationInfo
            ) {
                PeerAvatarView(
                    avatars: env.avatars, jid: viewModel.peer, account: viewModel.owner, iconSize: .small,
                    letterSource: viewModel.isSelfChat ? nil : viewModel.title, isRoom: viewModel.isGroupChat
                )
            }
        }
    }

    var headerLine: ChatHeaderLine {
        var line: ChatHeaderLine
        if let room = viewModel.room {
            line = .room(subtitle: room.subtitle, typists: room.state.typingNicks(now: room.now))
        } else {
            let presence = viewModel.peerPresence
            line = .contact(presence: presence.line, isTyping: presence.isTyping, isBlocked: viewModel.isBlocked)
        }
        line.timer = viewModel.disappearingSeconds
        return line
    }

    /// The padlock's long press: the chat's encryption, the one in force ticked.
    @ViewBuilder
    var encryptionChoice: some View {
        if let enabled = viewModel.encryptionSwitch, !viewModel.isEncryptionFixed {
            Button {
                if !enabled { viewModel.toggleEncryption() }
            } label: {
                Label(String(localized: "Chat.lock.omemo", defaultValue: "Encrypted (OMEMO)"), systemImage: enabled ? "checkmark" : "lock")
            }
            Button {
                if enabled { confirmingEncryptionOff = true }
            } label: {
                Label(String(localized: "Chat.lock.none", defaultValue: "Not encrypted"), systemImage: enabled ? "lock.open" : "checkmark")
            }
        }
        Button(String(localized: .omemoSecurityTitle), systemImage: "key", action: showEncryptionDetails)
    }

    var headerPadlock: ChatHeaderPadlock? {
        viewModel.room != nil
            ? ChatHeaderPadlock(roomSwitch: viewModel.encryptionSwitch)
            : ChatHeaderPadlock(security: viewModel.securityState)
    }

    /// The wide window's info panel is open beside this chat: its switch wears the accent.
    var isInfoPanelOpen: Bool {
        isChatPaneRoot && chatPane?.isInfoOpen == true
    }

    /// The chat header's menu: the same Mute / Unmute entries as the row's (NOTIFY.md §2).
    @ViewBuilder
    var headerMenu: some View {
        if let room = viewModel.room {
            roomMenu(room)
        } else {
            contactMenu
        }
    }

    /// A group's header menu (§5.4).
    @ViewBuilder
    func roomMenu(_ room: RoomViewModel) -> some View {
        Button(String(localized: "Rooms.info.title", defaultValue: "Group info"), systemImage: "info.circle", action: showConversationInfo)
        Button(String(localized: "Rooms.members.title", defaultValue: "Members"), systemImage: "person.3") {
            showMembers(room)
        }
        Button(String(localized: "Chat.search.menu", defaultValue: "Search"), systemImage: "magnifyingglass", action: viewModel.search.open)
        scheduledMessagesItem
        if channelNotifyRoom != nil {
            Button(String(localized: "Muc2.notify.menu", defaultValue: "Channel notifications…"), systemImage: "bell.badge") {
                showsChannelNotify = true
            }
        }
        if room.state.call.joined {
            Button(String(localized: "Rooms.call.open", defaultValue: "Return to the call"), systemImage: "phone.arrow.up.right", action: showGroupCall)
        }
        Button(
            viewModel.isPinned
                ? String(localized: "ChatsList.actions.unpin", defaultValue: "Unpin")
                : String(localized: "ChatsList.actions.pin", defaultValue: "Pin"),
            systemImage: viewModel.isPinned ? "pin.slash" : "pin"
        ) {
            Task { await viewModel.setPinned(!viewModel.isPinned) }
        }
        notifyMenu
        disappearingItem
        Button(String(localized: .omemoSecurityTitle), systemImage: "key", action: showEncryptionDetails)
        clearHistoryItem
        Divider()
        Button(String(localized: "Rooms.leave", defaultValue: "Leave group"), systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
            confirmLeave(room)
        }
    }

    var notifyMenu: some View {
        NotifyLevelMenu(
            level: viewModel.notifyLevel, isRoom: viewModel.isGroupChat, until: viewModel.entry?.muteEnd,
            onPick: { choice in Task { await viewModel.setNotify(choice) } }
        )
    }

    @ViewBuilder
    var contactMenu: some View {
        Button(
            viewModel.isSelfChat
                ? String(localized: "Chat.header.account", defaultValue: "Account")
                : String(localized: .contactInfoTitle),
            systemImage: "person.crop.circle",
            action: showConversationInfo
        )
        Button(String(localized: "Chat.search.menu", defaultValue: "Search"), systemImage: "magnifyingglass", action: viewModel.search.open)
        scheduledMessagesItem

        Button(
            viewModel.isPinned
                ? String(localized: "ChatsList.actions.unpin", defaultValue: "Unpin")
                : String(localized: "ChatsList.actions.pin", defaultValue: "Pin"),
            systemImage: viewModel.isPinned ? "pin.slash" : "pin"
        ) {
            Task { await viewModel.setPinned(!viewModel.isPinned) }
        }

        if !viewModel.isSelfChat {
            notifyMenu
            disappearingItem

            if viewModel.supportsOMEMO {
                Button(String(localized: .omemoSecurityTitle), systemImage: "key", action: showEncryptionDetails)
            }
        }

        clearHistoryItem

        if !viewModel.isSelfChat {
            // Not a domain's chat (a server's notices, a gateway): its block
            // would take everyone on it (`ReportTarget.isReportable`).
            if ReportTarget.isReportable(viewModel.peer, account: viewModel.owner) {
                Divider()

                Button(String(localized: "Report.action", defaultValue: "Report…"), systemImage: "exclamationmark.bubble", action: reportChat)
            }

            if viewModel.isBlocked {
                Button(
                    String(localized: "ChatsList.actions.unblock", defaultValue: "Unblock contact"),
                    systemImage: "hand.raised.slash"
                ) {
                    Task { await viewModel.unblock() }
                }
            } else {
                Button(
                    String(localized: "ChatsList.actions.block"),
                    systemImage: "hand.raised.fill",
                    role: .destructive,
                    action: confirmBlock
                )
            }
        }
    }

    /// a line of its own, not red: red is for what removes or blocks the contact (anotherim-js local-delete.ts)
    @ViewBuilder
    var clearHistoryItem: some View {
        if viewModel.canClearHistory {
            Divider()
            Button(ClearHistory.menuTitle, systemImage: "eraser", action: confirmClearHistory)
        }
    }

    /// The chat's scheduled messages, while it has any (ScheduledMessagesScreen.swift).
    /// The chat's disappearing-messages timer, the one in force ticked: a
    /// contact's, or a room's we moderate.
    @ViewBuilder
    var disappearingItem: some View {
        if viewModel.canSetDisappearing {
            let disappearing = viewModel.disappearing
            Menu {
                // a submenu shows no section headings: the note is a line of its own
                Text(disappearingNote)
                Picker(selection: Binding(get: { disappearing.seconds }, set: { value in
                    Task { await disappearing.set(value) }
                })) {
                    ForEach(disappearing.choices, id: \.self) { seconds in
                        Text(DisappearingWords.label(seconds)).tag(seconds)
                    }
                } label: {
                    EmptyView()
                }
                .pickerStyle(.inline)
            } label: {
                Text(String(localized: "Chat.disappearing.title", defaultValue: "Disappearing Messages"))
                Text(DisappearingWords.label(disappearing.seconds))
                Image(systemName: "timer")
            }
        }
    }

    /// What a timer does here: with full history on this device keeps a copy;
    /// only moderators see a room's, so it need not say so.
    var disappearingNote: String {
        if env.privacySettings.isOn(.preserveHistory) {
            return String(localized: "Chat.disappearing.note.kept", defaultValue: "Messages vanish this long after sending. A copy stays here.")
        }
        return viewModel.room != nil
            ? String(localized: "Chat.disappearing.note.room", defaultValue: "Messages vanish for every member this long after sending.")
            : String(localized: "Chat.disappearing.note", defaultValue: "Messages vanish on both sides this long after sending.")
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

    @ViewBuilder
    var scheduledMessagesItem: some View {
        if !viewModel.schedule.messages.isEmpty {
            Button(String(localized: "Chat.scheduled.menu", defaultValue: "Scheduled messages"), systemImage: "clock", action: showScheduledMessages)
        }
    }

    func showScheduledMessages() {
        router.showScreen(.sheet) { _ in
            ScheduledMessagesScreen(schedule: viewModel.schedule, chatName: viewModel.title)
        }
    }

    var showsSecurityStatus: Bool {
        viewModel.securityState?.isShown == true
    }

    var roomBanner: RoomPresentation.Banner? {
        viewModel.room?.banner
    }

    var showsTopSurface: Bool {
        showsSecurityStatus || roomBanner != nil || viewModel.pins.current != nil || viewModel.contactRequest.asking != nil
    }

    /// Everything above the history in one measured stack: its height is the
    /// list's top inset, so ScrollEngine keeps the reader's place whenever a
    /// banner comes or goes (GROUPCHATS-SPEC.md §0 p. 4).
    @ViewBuilder
    var topSurface: some View {
        if showsTopSurface {
            VStack(spacing: 0) {
                ChatRequestBar(request: viewModel.contactRequest, chatName: viewModel.title) {
                    // a gateway the account's server lists is not reported
                    if viewModel.contactRequest.gateway != nil {
                        Task { await viewModel.contactRequest.decline() }
                    } else {
                        confirmingDecline = true
                    }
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
                        onShowInfo: showConversationInfo
                    )
                }
                ChatPinnedBar(pins: viewModel.pins, window: viewModel.pinnedRows) { stamp in
                    viewModel.goto(timestamp: stamp)
                }
            }
            .transition(.move(edge: .top).combined(with: .opacity))
            .onGeometryChange(for: CGFloat.self) { geometry in
                geometry.size.height
            } action: { newHeight in
                securityStatusHeight = newHeight
            }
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

    /// C1: the "older" pill -- Loading, Offline, or the error with Retry.
    @ViewBuilder
    var historyPill: some View {
        if let error = viewModel.historyError {
            HStack(spacing: SharedStyle.Space.x4) {
                Image(systemName: "exclamationmark.triangle")
                Text(error)
                    .lineLimit(1)
                Button(String(localized: .globalRetry), action: viewModel.retry)
                    .buttonStyle(.borderless)
            }
            .font(SharedStyle.Fonts.caption2)
            .foregroundStyle(SharedStyle.Colors.Text.main)
            .padding(.horizontal, SharedStyle.Space.x12)
            .padding(.vertical, SharedStyle.Space.x6)
            .materialBackground(cornerRadius: SharedStyle.CornerRadius.big)
        } else if viewModel.isLoadingOlder, !viewModel.items.isEmpty {
            ProgressView()
                .controlSize(.small)
                .padding(SharedStyle.Space.x8)
                .materialBackground(cornerRadius: SharedStyle.CornerRadius.big)
        }
    }

    var showsJumpButton: Bool {
        !isAtBottom || !viewModel.atTail
    }

    /// Jump to latest: a scroll when the window holds the tail, a reload from the newest page when it left it.
    func jumpToLatest() {
        if viewModel.atTail {
            scrollCommand = .scrollToBottom(animated: true)
        } else {
            viewModel.resetToBottom()
            scrollCommand = .scrollToBottom(animated: false)
        }
        scrollCommandToken &+= 1
    }

    /// The mentions of us not seen yet over jump to latest; either alone takes the lowest place.
    var jumpButtons: some View {
        VStack(spacing: SharedStyle.Space.x12) {
            if viewModel.search.isOpen {
                searchStepButtons
            } else {
                if !viewModel.unreadMentions.isEmpty {
                    mentionsButton
                }
                if showsJumpButton {
                    jumpButton
                }
            }
        }
        .padding(.trailing, SharedStyle.Space.x12)
        .padding(.bottom, inputHeight + SharedStyle.Space.x8)
        .animation(.default, value: viewModel.unreadMentions.isEmpty)
    }

    var mentionsButton: some View {
        Button(action: viewModel.gotoNextMention) {
            jumpFace("at")
        }
        .contextMenu {
            Button(String(localized: "Chat.mentions.markRead", defaultValue: "Mark all mentions as read"), systemImage: "checkmark.circle") {
                viewModel.markMentionsRead()
            }
        }
        // over the menu's button, not in it: the menu lifts the button alone and cut the count off
        .overlay(alignment: .top) {
            SharedUnreadBadge(count: UInt64(viewModel.unreadMentions.count))
                .alignmentGuide(.top) { $0[VerticalAlignment.center] }
                .allowsHitTesting(false)
        }
        .accessibilityLabel(String(localized: "Chat.nextMention", defaultValue: "Next mention"))
        .accessibilityValue(String(viewModel.unreadMentions.count))
        .accessibilityIdentifier("chat.nextMention")
        .transition(.scale.combined(with: .opacity))
    }

    /// While the chat is searched: the older hit above, the newer below.
    @ViewBuilder
    var searchStepButtons: some View {
        if viewModel.search.hasSearched, !viewModel.search.hits.isEmpty {
            Button(action: viewModel.search.older) {
                jumpFace("chevron.up")
            }
            .disabled(!viewModel.search.hasOlder)
            .opacity(viewModel.search.hasOlder ? 1 : 0.5)
            .accessibilityLabel(String(localized: "Chat.search.older", defaultValue: "Previous result"))
            .accessibilityIdentifier("chat.search.older")
            Button(action: viewModel.search.newer) {
                jumpFace("chevron.down")
            }
            .disabled(!viewModel.search.hasNewer)
            .opacity(viewModel.search.hasNewer ? 1 : 0.5)
            .accessibilityLabel(String(localized: "Chat.search.newer", defaultValue: "Next result"))
            .accessibilityIdentifier("chat.search.newer")
        }
    }

    var jumpButton: some View {
        Button(action: jumpToLatest) {
            jumpFace("arrow.down")
        }
        .accessibilityLabel(String(localized: "Chat.jumpToLatest", defaultValue: "Go to the latest message"))
        .accessibilityIdentifier("chat.jumpToLatest")
    }

    /// The composer's buttons' size, grown with the text as theirs is.
    func jumpFace(_ systemImage: String) -> some View {
        Image(systemName: systemImage)
            .font(SharedStyle.Fonts.glyph)
            .foregroundStyle(SharedStyle.Colors.Elements.active)
            .composerGlyphFrame()
            .padding(SharedStyle.Composer.buttonPadding)
            .materialBackground(cornerRadius: SharedStyle.CornerRadius.big)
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
            SharedTopBarButton(image: Image(systemName: "xmark")) {
                viewModel.selection.clear()
            }
            .accessibilityLabel(String(localized: "Chat.selection.clear", defaultValue: "Clear selection"))
            .accessibilityIdentifier("chat.selection.clear")
        } else if !isChatPaneRoot {
            SharedTopBarButton(
                image: Image(systemName: "chevron.left"),
                action: {
                    router.dismissScreen()
                }
            )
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
    func pinMenu(_ message: TackyMessage) -> ChatPinMenu {
        let pins = viewModel.pins
        return ChatPinMenu(
            canPin: ChatPinsModel.canPin(message),
            mine: pins.isPinnedForMe(message),
            shared: pins.isPinnedShared(message),
            canShare: viewModel.canPinShared,
            forEveryone: pins.sharedIsForEveryone
        )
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

    /// "View XML", once the menu that asked for it is down
    func showXML(of message: TackyMessage) {
        Task { @MainActor in
            await Task.yield()
            xmlMessage = message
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
            router.showScreen(.push) { _ in
                ChatScreen(viewModel: ChatViewModel(appEnv: env, owner: viewModel.owner, peer: alt, isRoom: true))
            }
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
            RoomMembersScreen(room: room, env: env, onMention: mention)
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
            router.askCallWithoutEncryption(
                onYes: {
                    Task {
                        if await room.callWithoutEncryption() { showGroupCall() }
                    }
                },
                onNo: { room.clearCallAsk = nil }
            )
        }
    }

    /// Join the call a `call_invite` row points at, then its screen; the
    /// question first when libtacky refuses it as unencrypted (1.3.0-rc9).
    func joinCall(from message: TackyMessage, video: Bool, allowClear: Bool = false) {
        Task {
            switch await viewModel.joinCall(from: message, video: video, allowClear: allowClear) {
            case .joined:
                if let invite = message.callInvite, invite.voice { showVoiceCall(channel: invite.room) } else { showGroupCall() }

            case .notEncrypted:
                router.askCallWithoutEncryption(onYes: { joinCall(from: message, video: video, allowClear: true) })

            case .failed:
                break
            }
        }
    }

    func showGroupCall() {
        guard let room = viewModel.room else { return }
        router.showScreen(.fullScreenCover) { _ in
            GroupCallScreen(room: room)
        }
    }

    /// A MUC2 voice channel's call, joined from its invite (libtacky 1.3).
    func showVoiceCall(channel: String) {
        let owner = viewModel.owner
        router.showScreen(.fullScreenCover) { [env] _ in
            Muc2VoiceCallScreen(env: env, owner: owner, channel: channel, title: env.muc2Voice.info(owner, channel)?.name ?? channel)
        }
    }

    func showMemberCard(_ nick: String) {
        guard let room = viewModel.room else { return }
        router.showModal {
            RoomMemberCard(room: room, nick: nick, onMention: { mention($0) })
        }
    }

    /// "Read by N people" of our message, from its menu's views line
    /// (ChatRoomViews.swift): in a room each reader's card opens over it; a
    /// 1:1 chat's one row is the peer and when they read.
    func showReaders(_ readBy: ChatReadBy) {
        guard !readBy.isEmpty else { return }
        let room = viewModel.room
        let owner = viewModel.owner
        isInputFocused = false
        // After the menu is down, as Forward's window opens.
        Task { @MainActor in
            await Task.yield()
            router.showModal(size: .list) {
                ChatReadersPage(room: room, owner: owner, readBy: readBy, onMention: { mention($0) })
            }
        }
    }

    /// A room member's `@nick` the sender's app sent as words only, marked
    /// as a mention (`RoomMentions.mentions`).
    func withNickMentions(_ container: ChatMessageContainerItem) -> ChatMessageContainerItem {
        let body = container.message.body
        guard let room = viewModel.room, body.contains("@") else { return container }
        var config = container.config
        config.nickMentions = RoomMentions.mentions(in: body, room: room.roomJID, nicks: room.state.mentionCandidates.map(\.nick))
        return ChatMessageContainerItem(message: container.message, config: config)
    }

    /// A link in a bubble's words: a mention opens the person, an `xmpp:`
    /// address goes to the app's own links, the rest to the system.
    func openBodyLink(_ url: URL) -> OpenURLAction.Result {
        if let uri = BodyLinks.mentionURI(of: url) {
            openMention(uri)
            return .handled
        }
        if url.scheme?.lowercased() == "xmpp" {
            env.links.receive(text: url.absoluteString)
            return .handled
        }
        return .systemAction
    }

    /// In a room, the occupant's or the member's card; else the contact's page.
    func openMention(_ uri: String) {
        if let room = viewModel.room, let nick = RoomMentions.nick(fromURI: uri, room: room.roomJID) {
            showMemberCard(nick)
            return
        }
        let address = uri.dropFirst("xmpp:".count).prefix { $0 != "?" }
        guard uri.lowercased().hasPrefix("xmpp:"), let jid = try? BareJID(String(address)), jid != viewModel.owner else { return }
        if let room = viewModel.room, let member = room.state.mentionCandidates.first(where: { $0.jid == jid.rawValue }) {
            router.showModal {
                RoomMemberCard(room: room, nick: member.isPresent ? member.nick : "", memberJID: member.jid, onMention: { mention($0) })
            }
            return
        }
        router.showScreen(.push) { _ in
            ContactInfoScreen(viewModel: .init(appEnv: env, owner: viewModel.owner, peerJID: jid))
        }
    }

    /// A 1:1 chat with an occupant whose real JID the room shows.
    func openPrivateChat(_ jid: BareJID) {
        router.showScreen(.push) { _ in
            ChatScreen(viewModel: ChatViewModel(appEnv: env, owner: viewModel.owner, peer: jid))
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
    /// retraction, our own rows only) or for us (`message delete`, any row,
    /// the others keep it). Several picked messages get the choices all of
    /// them allow, and the one chosen ends the selection.
    func confirmDelete(_ messages: [TackyMessage]) {
        let canRetract = !messages.isEmpty && messages.allSatisfy(viewModel.canRetract)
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
                    messages.forEach(viewModel.retract)
                } label: {
                    Text(String(localized: "Chat.message.actions.deleteForEveryone", defaultValue: "Delete for Everyone"))
                }
            }
            Button(role: .cancel) {} label: {
                Text(String(localized: .globalCancel))
            }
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

    /// The stranger's gate's Report…, for one who wrote to us.
    var gateReport: (() -> Void)? {
        guard ReportRequest.offersAtGate(presenceGate, chat: viewModel.peer, account: viewModel.owner, messages: viewModel.messages) else { return nil }
        return { reportChat() }
    }

    /// Report… the person the chat is with, with what they last sent.
    func reportChat() {
        reportRequest = ReportTarget.person(
            viewModel.peer, name: viewModel.title, account: viewModel.owner, messages: viewModel.messages
        ).map(ReportRequest.report)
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

    /// NOTIFY.md §4: Block is confirmed.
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
        router.showAlert(
            .alert,
            title: String(localized: "ChatsList.actions.block"),
            subtitle: String(localized: "ChatsList.block.message", defaultValue: "The server will refuse messages and calls from this contact")
        ) {
            Button(role: .cancel) {} label: {
                Text(String(localized: .globalCancel))
            }
            Button(role: .destructive) {
                Task { await viewModel.block() }
            } label: {
                Text(String(localized: "ChatsList.actions.block"))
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
