import SwiftfulRouting
import SwiftUI
import UIKit

/// The chat: the history (`ScrollEngineListView` over the view model's rows) under the own bar and its strips,
/// the composer or a gate under it, the floating buttons, and what opens over it. Its parts live beside it:
/// the bar (ChatScreen+Bar), the rows (ChatScreen+Rows), the composer (ChatScreen+Composer), the acts
/// (ChatScreen+Actions). Their state is the screen's, so it is not private.
struct ChatScreen: View {
    @Environment(\.router) var router
    @Environment(\.chatPane) var chatPane
    @Environment(\.replaceChat) var replaceChat
    @Environment(\.isChatPaneRoot) var isChatPaneRoot
    @Environment(\.isChatPaneCovered) var isChatPaneCovered
    @Environment(\.isWideWindow) var isWideWindow
    @Environment(\.displayScale) var displayScale
    @Environment(\.colorScheme) var colorScheme
    @EnvironmentObject var env: AppEnvironment
    @StateObject var viewModel: ChatViewModel
    @StateObject var hold: ChatScreenHold
    @StateObject var openingKeyboard = ChatOpeningKeyboard()
    /// whether the composer has the keys; plain state, as the field is a UIKit view focus does not reach
    @State var isInputFocused = false
    /// no page pushed over it in the pane: Esc is this screen's
    @State var isOnTop = false
    @State var hasAppeared = false

    @State var barHeight: CGFloat = 0
    @State var composerHeight: CGFloat = 0
    @State var scrollCommand: ScrollEngineScrollCommand<ChatScreenItem.ID> = .none
    @State var scrollCommandToken: UInt64 = 0
    @State var isAtBottom = true
    /// something the chat takes is dragged over it
    @State var isDropTargeted = false

    @State var editingMessage: TackyMessage?
    @State var replyingToMessage: TackyMessage?
    @State var reactionPickerMessage: TackyMessage?
    @State var historyMessage: TackyMessage?
    @State var moderatingMessage: TackyMessage?
    @State var moderationReason = ""
    @State var rejoinPrompt: RoomJoinError?
    @State var rejoinText = ""
    @State var reportRequest: ReportRequest?
    @State var confirmingEncryptionOff = false
    /// the message lifted with its menu
    @State var menuTarget: ChatMenuTarget?
    /// a pin for both or for everyone to be taken away, asked first
    @State var asksUnpinShared: TackyMessage?
    /// the message whose stored stanza is shown
    @State var xmlMessage: TackyMessage?
    /// a file from the message menu, in the share sheet
    @State var shareFile: AttachmentFileItem?
    /// a contact request's Decline, asked with Decline and Report…
    @State var confirmingDecline = false
    /// "Format text": turned over, every styled row is another height
    @AppStorage(MessageStyling.defaultsKey) var stylingOn = true

    /// the most files the composer's tray holds
    static let attachmentLimit = 8

    init(viewModel: ChatViewModel) {
        _viewModel = StateObject(wrappedValue: viewModel)
        _hold = StateObject(wrappedValue: ChatScreenHold(chat: viewModel))
    }

    var body: some View {
        roomPresentation(chat)
    }

    private var chat: some View {
        list
            .safeAreaInset(edge: .bottom, spacing: 0) {
                composerArea
            }
            // the keyboard's room is the composer's own while an opening chat waits for it
            .ignoresSafeArea(.keyboard, edges: openingKeyboard.reserve > 0 ? .bottom : [])
            .gradientBackground()
            .overlay(alignment: .top) {
                historyPill
                    .padding(.top, barHeight + SharedStyle.Space.x8)
            }
            .overlay(alignment: .bottomTrailing) {
                floatingButtons
            }
            .overlay(alignment: .bottom) {
                mentionSuggestions
            }
            .overlay {
                if viewModel.isInitialLoading && viewModel.items.isEmpty {
                    ProgressView()
                }
            }
            .background { escapeKey }
            .focusedSceneValue(\.openChatSearch, isOnTop ? viewModel.search.open : nil)
            .kitBar(
                titleLeads: true,
                leading: { barLeading },
                title: { barTitle },
                trailing: { if !isSelecting && !isSearching { barTrailing } },
                strip: { barStrips },
                onHeight: { barHeight = $0 }
            )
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
            .overlay { messageMenu }
            .sensoryFeedback(.impact(weight: .medium), trigger: menuTarget) { _, now in now != nil }
            .modifier(ChatFeatureAsks(screen: self))
            .onChange(of: chatPane?.latestRequests) { _, _ in
                if isChatPaneRoot { jumpToLatest() }
            }
            .onChange(of: viewModel.scrollRequest) { _, request in
                guard let request else { return }
                scroll(.scrollToItem(id: request.id, position: request.position, animated: request.animated))
            }
            .onChange(of: viewModel.lastError) { _, error in
                guard let error else { return }
                router.showStatusToast(.warning(title: error))
                viewModel.clearLastError()
            }
            .onChange(of: viewModel.isBlocked) { _, blocked in
                guard blocked else { return }
                editingMessage = nil
                replyingToMessage = nil
                isInputFocused = false
            }
            .sheet(item: $reactionPickerMessage) { message in
                ChatReactionPicker(
                    preferences: EmojiPreferences.for(environment: env),
                    selectedReactions: Set(message.reactions.filter { $0.value.mine }.map(\.key)),
                    onSelect: { viewModel.react($0, on: message) }
                )
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
            }
            .sheet(item: $historyMessage) { message in
                ChatHistorySheet(load: { try await viewModel.revisions(of: message) })
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            }
            .onAppear {
                if !hasAppeared, viewModel.canSend {
                    openingKeyboard.open(takesKeys: takesKeysOnEntry)
                }
                hasAppeared = true
                showOrCover()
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

    /// The history under the bar and over the composer: the collection view adds the device's safe area itself,
    /// the bar's and the composer's heights are its insets, so the list runs under both.
    private var list: some View {
        ScrollEngineListView(
            items: viewModel.markedItems,
            cellContent: cellContent,
            cellGround: { item in
                guard case .message(let container) = item else { return .clear }
                return ChatMessageRow.wash(container, isGroupChat: viewModel.isGroupChat)
            },
            isLoadingOlder: viewModel.isLoadingOlder,
            contentInsets: .init(top: barHeight, left: 0, bottom: composerHeight + openingKeyboard.reserve + SharedStyle.Composer.gapAbove, right: 0),
            scrollCommand: scrollCommand,
            scrollCommandToken: scrollCommandToken,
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
        .ignoresSafeArea(.container, edges: [.top, .bottom])
    }

    func scroll(_ command: ScrollEngineScrollCommand<ChatScreenItem.ID>) {
        scrollCommand = command
        scrollCommandToken &+= 1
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

// MARK: - Over the list

extension ChatScreen {
    /// Older history: loading, or why it did not come with Retry.
    @ViewBuilder
    var historyPill: some View {
        if let error = viewModel.historyError {
            HStack(spacing: SharedStyle.Space.x8) {
                Image(systemName: "exclamationmark.triangle")
                    .accessibilityHidden(true)
                Text(error)
                    .lineLimit(2)
                Button(String(localized: .globalRetry), action: viewModel.retry)
                    .font(SharedStyle.Fonts.footnote.weight(.semibold))
                    .foregroundStyle(SharedStyle.Colors.Elements.active)
                    .frame(minHeight: SharedStyle.Size.hitTarget)
            }
            .font(SharedStyle.Fonts.footnote)
            .foregroundStyle(SharedStyle.Colors.Text.main)
            .padding(.horizontal, SharedStyle.Space.x12)
            .kitGlass(in: Capsule())
            .padding(.horizontal, SharedStyle.Space.x16)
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

    /// To the latest message: a scroll while the window holds the tail, else the newest page read again.
    var floatingButtons: some View {
        VStack(spacing: SharedStyle.Space.x12) {
            if isSearching {
                ChatSearchSteps(search: viewModel.search)
            }
            mentionButton
            jumpButton
        }
        .padding(.trailing, SharedStyle.Space.x12)
        .padding(.bottom, composerHeight + SharedStyle.Space.x12)
    }

    /// over the jump to the latest (style guide 4в3): the mentions of us not seen yet in a group, a tap the oldest,
    /// held Mark all mentions as read
    @ViewBuilder
    private var mentionButton: some View {
        let count = viewModel.unreadMentions.count
        if viewModel.isGroupChat, count > 0, !isSearching {
            KitFloatingButton(systemImage: "at", label: ChatMentions.nextTitle, badge: UInt64(count), action: viewModel.gotoNextMention)
                .kitHoldMenu {
                    [.item(KitMenuItem(id: "mentions.read", title: ChatMentions.markReadTitle, systemImage: "checkmark.circle", action: viewModel.markMentionsRead))]
                }
                .accessibilityAction(named: ChatMentions.markReadTitle, viewModel.markMentionsRead)
                .accessibilityIdentifier("chat.nextMention")
                .transition(.scale.combined(with: .opacity))
        }
    }

    @ViewBuilder
    private var jumpButton: some View {
        if showsJumpButton {
            KitFloatingButton(
                systemImage: "chevron.down",
                label: String(localized: "Chat.jumpToLatest", defaultValue: "Go to the latest message"),
                action: jumpToLatest
            )
            .accessibilityIdentifier("chat.jumpToLatest")
            .transition(.scale.combined(with: .opacity))
        }
    }

    func jumpToLatest() {
        if viewModel.atTail {
            scroll(.scrollToBottom(animated: true))
        } else {
            viewModel.resetToBottom()
            scroll(.scrollToBottom(animated: false))
        }
    }

    /// Esc at the root of the wide window's pane and on top: one step back at a time.
    @ViewBuilder
    var escapeKey: some View {
        if isChatPaneRoot, isOnTop {
            Button(String(localized: "Kit.back", defaultValue: "Back"), action: escape)
                .keyboardShortcut(.cancelAction)
                .opacity(0)
                .accessibilityHidden(true)
        }
    }

    func escape() {
        guard !Self.isWindowCovered else { return }
        if isSearching {
            viewModel.search.close()
        } else if isSelecting {
            viewModel.selection.clear()
        } else if editingMessage != nil || replyingToMessage != nil {
            editingMessage = nil
            replyingToMessage = nil
        } else if viewModel.pendingForward != nil {
            viewModel.pendingForward = nil
        } else if isInfoPanelOpen {
            chatPane?.closeInfo()
        } else {
            close()
        }
    }

    /// A sheet, a modal or the call over the key window: a key it does not take is not the chat's to act on
    /// behind it (Esc, and `MainScreen`'s Next and Previous Chat).
    static var isWindowCovered: Bool {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)?
            .rootViewController?
            .presentedViewController != nil
    }
}
