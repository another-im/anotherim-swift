import SwiftfulRouting
import SwiftUI

/// One chat row: avatar, name, the last message (or the draft, NOTIFY.md §3),
/// the unread badge with the crossed bell of a muted chat (NOTIFY.md §2), the
/// context menu with Mark as read, Pin, Mute / Unmute, Block / Unblock and
/// Close, and the swipes (`ChatListSwipe`): to the left Close and Mute, to
/// the right Read and Pin.
struct ChatListRow: View {
    @EnvironmentObject private var env: AppEnvironment
    @Environment(\.router) private var router
    @Environment(\.chatPane) private var chatPane
    /// Not observed: the picture observes its own pair (`PeerAvatarView`).
    let avatars: AvatarService

    let item: ChatListItem
    let displayName: String
    let isBlocked: Bool
    let onMute: (MuteChoice) -> Void
    let onUnmute: () -> Void
    /// A level from the Notifications menu.
    var onNotify: (ChatNotifyChoice) -> Void = { _ in }
    let onPin: (Bool) -> Void
    let onBlock: (() -> Void)?
    let onUnblock: (() -> Void)?
    /// The row's close (web's `closeEntry`): nil where there is none (the
    /// self chat); a room we are in asks first (`closeLeavesRoom`).
    var onClose: (() -> Void)?
    /// Moves the read point to the newest message (or takes a mark away);
    /// nil where nothing is unread.
    var onMarkRead: (() -> Void)?
    /// Marks a read chat unread (libtacky 1.2.5); nil where it is unread already.
    var onMarkUnread: (() -> Void)?
    /// The side this row's swipe is open on, and whether any row's is.
    var swipeOpenEdge: ChatListSwipe.Edge?
    var isAnySwipeOpen = false
    /// The tabs swipe across the list: the row moves only from the edges.
    var swipesFromEdges = false
    var onSwipeOpenChange: (ChatListSwipe.Edge?) -> Void = { _ in }
    var onAcceptInvite: (() -> Void)?
    var onDeclineInvite: (() -> Void)?

    private var entry: ChatEntry { item.entry }
    /// A room's level; nil for a 1:1 chat.
    private var roomLevel: RoomPresentation.NotificationMode? {
        entry.isRoom ? RoomPresentation.NotificationMode(entry: entry) : nil
    }
    /// The crossed bell: a muted chat, a room only when silenced outright
    /// (mentions only, a room's default, is not muted).
    private var isMuted: Bool {
        roomLevel.map { $0 == .none } ?? entry.isMuted()
    }

    var body: some View {
        ChatListSwipeRow(
            leading: leadingActions,
            trailing: trailingActions,
            openEdge: swipeOpenEdge,
            edgesOnly: swipesFromEdges,
            onOpenChange: onSwipeOpenChange,
            content: { row }
        )
        .accessibilityActions {
            if let onMarkRead {
                Button(markReadTitle, action: onMarkRead)
            }
            if let onMarkUnread {
                Button(markUnreadTitle, action: onMarkUnread)
            }
            Button(pinTitle) { onPin(entry.pinned == 0) }
            if let onClose {
                Button(closeTitle, action: onClose)
            }
        }
    }

    /// Signal's measure: a large avatar, the name with the time at its
    /// end, two lines of the last message beside a column of marks (the
    /// unread count, the crossed bell, the pin), a rule under the text. A
    /// pinned chat stays among the others, marked by its pin and a tint.
    /// Every row is one height (two preview lines kept, the name at the
    /// top), so the lazy list never measures a row twice.
    private var row: some View {
        HStack(spacing: SharedStyle.Space.x12) {
            avatar

            VStack(alignment: .leading, spacing: SharedStyle.Space.x2) {
                HStack(alignment: .firstTextBaseline, spacing: SharedStyle.Space.x6) {
                    if entry.isRoom {
                        Image(systemName: "person.2.fill")
                            .font(SharedStyle.Fonts.caption2)
                            .foregroundStyle(subColor)
                            .accessibilityLabel(String(localized: "ChatsList.group", defaultValue: "Group"))
                    }

                    Text(displayName)
                        .foregroundStyle(nameColor)
                        .font(SharedStyle.Fonts.rowTitle)
                        .italic(entry.isRoom && entry.roomState == "joining")
                        .lineLimit(1)

                    Spacer(minLength: SharedStyle.Space.x8)

                    deliveryStatus

                    if let date = entry.lastActivityDate {
                        Text(date.chatListDateString())
                            .font(SharedStyle.Fonts.rowDate)
                            .foregroundStyle(isOpenInPane ? subColor : hasUnread && !isMuted ? SharedStyle.Colors.Elements.active : SharedStyle.Colors.Text.sub)
                            .fixedSize()
                    }
                }

                strangerAddressLine

                if entry.invited, let onAcceptInvite, let onDeclineInvite {
                    HStack(spacing: SharedStyle.Space.x6) {
                        Text(String(localized: "Rooms.invite.title", defaultValue: "Group invitation"))
                            .foregroundStyle(SharedStyle.Colors.Elements.active)
                            .font(SharedStyle.Fonts.rowPreview)
                            .lineLimit(1)
                        Spacer()
                        Button(String(localized: "Rooms.invite.accept", defaultValue: "Join"), action: onAcceptInvite)
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        Button(String(localized: "Rooms.invite.decline", defaultValue: "Decline"), role: .destructive, action: onDeclineInvite)
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                } else {
                    HStack(alignment: .top, spacing: SharedStyle.Space.x8) {
                        Group {
                            if hasDraft {
                                draftLine
                            } else {
                                previewLine
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .topLeading)

                        marks
                            .padding(.top, SharedStyle.Space.x2)
                    }
                }
            }
            // the name keeps its place whatever is under it: the text starts at the row's top
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .padding(.horizontal, SharedStyle.Space.x16)
        .padding(.vertical, SharedStyle.ChatList.rowPadding)
        .background(rowBackground)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(SharedStyle.Colors.Shape.separator)
                .frame(height: 1)
                .padding(.leading, Self.ruleInset)
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: tapped)
        .contextMenu {
            menuContent
        }
    }

    /// The marks at the preview's end: blocked, mentioned, muted, then the
    /// count (or the marked-unread dot), else the pin of a pinned chat.
    private var marks: some View {
        HStack(spacing: SharedStyle.Space.x4) {
            if isBlocked {
                Image(systemName: "hand.raised.fill")
                    .font(SharedStyle.Fonts.rowDate)
                    .foregroundStyle(subColor)
                    .accessibilityLabel(String(localized: "Chat.status.blocked"))
            }

            if isMuted {
                Image(systemName: "bell.slash.fill")
                    .font(SharedStyle.Fonts.rowDate)
                    .foregroundStyle(subColor)
                    .accessibilityLabel(String(localized: "ChatsList.muted", defaultValue: "Muted"))
            } else {
                ChatRowNotifyMark(entry: entry, color: subColor)
            }

            if entry.unreadMentions > 0 {
                Text("@")
                    .font(SharedStyle.Fonts.badge)
                    .foregroundStyle(Color.white)
                    .frame(width: 20, height: 20)
                    .background(SharedStyle.Colors.Elements.activeFill, in: Circle())
                    .opacity(isMuted ? 0.45 : 1)
                    .accessibilityLabel(String(localized: "ChatsList.mentioned", defaultValue: "Mentioned"))
            }

            if entry.unread > 0 {
                SharedUnreadBadge(count: UInt64(entry.unread))
                    .opacity(isMuted ? 0.45 : 1)
            } else if entry.markedUnread {
                // Marked unread with nothing counted: a dot, as Mail and Messages draw it.
                Circle()
                    .fill(SharedStyle.Colors.Elements.active)
                    .frame(width: 12, height: 12)
                    .opacity(isMuted ? 0.45 : 1)
                    .accessibilityLabel(String(localized: "ChatsList.markedUnread", defaultValue: "Marked as unread"))
            } else if entry.pinned > 0 {
                Image(systemName: "pin.fill")
                    .font(SharedStyle.Fonts.rowDate)
                    .rotationEffect(.degrees(45))
                    .foregroundStyle(subColor)
                    .accessibilityLabel(String(localized: "ChatsList.pinned", defaultValue: "Pinned"))
            }
        }
    }

    /// The last message, two lines kept; only a message that went
    /// unencrypted says so (an open lock), as everything else is sealed. A
    /// file is its kind's glyph and its word or caption, as anotherim-js
    /// draws it, never its picture. The lock is a glyph inside the one run
    /// of text, so a wrapped line starts at the column's edge under it, and
    /// nothing is laid over the words.
    private var previewLine: some View {
        let preview = Preview(entry: entry)
        return (leadingMark + preview.words)
            .foregroundStyle(isContactRequest ? (isOpenInPane ? .white : SharedStyle.Colors.Elements.active) : subColor)
            .font(SharedStyle.Fonts.rowPreview)
            .lineLimit(previewLines, reservesSpace: true)
            .accessibilityLabel(preview.spoken)
    }

    private var hasUnread: Bool {
        entry.unread > 0 || entry.markedUnread
    }

    @ViewBuilder private var menuContent: some View {
        // Why a room is not joined, over its actions (anotherim-js `roomStatusLine`).
        if let status = RoomPresentation.rowStatusLine(entry) {
            Section(status) {}
        }
        Button(String(localized: .chatsListActionsSendMessage), systemImage: "message", action: openChat)

        if let onMarkRead {
            Button(markReadTitle, systemImage: "checkmark.message", action: onMarkRead)
        }
        if let onMarkUnread {
            Button(markUnreadTitle, systemImage: "message.badge", action: onMarkUnread)
        }

        Button(pinTitle, systemImage: entry.pinned > 0 ? "pin.slash" : "pin") {
            onPin(entry.pinned == 0)
        }

        if !item.isSelfChat {
            NotifyLevelMenu(level: ChatNotifyLevel(entry: entry), isRoom: entry.isRoom, until: entry.muteEnd, onPick: onNotify)
        }

        // A room's leave is its close (web's "Leave and close…"), below.
        if !entry.isRoom, let onUnblock, isBlocked {
            Button(
                String(localized: "ChatsList.actions.unblock", defaultValue: "Unblock contact"),
                systemImage: "hand.raised.slash",
                action: onUnblock
            )
        } else if !entry.isRoom, let onBlock {
            Button(
                String(localized: "ChatsList.actions.block"),
                systemImage: "hand.raised.fill",
                role: .destructive,
                action: onBlock
            )
        }

        if let onClose {
            Button(
                closeTitle,
                systemImage: item.closeLeavesRoom ? "rectangle.portrait.and.arrow.right" : "xmark",
                role: item.closeLeavesRoom ? .destructive : nil,
                action: onClose
            )
        }
    }

    private var markReadTitle: String {
        String(localized: "ChatsList.actions.markRead", defaultValue: "Mark as read")
    }

    private var markUnreadTitle: String {
        String(localized: "ChatsList.actions.markUnread", defaultValue: "Mark as unread")
    }

    private var pinTitle: String {
        entry.pinned > 0
            ? String(localized: "ChatsList.actions.unpin", defaultValue: "Unpin")
            : String(localized: "ChatsList.actions.pin", defaultValue: "Pin")
    }

    /// Web's `closeEntry`: "Leave and close…" for a room we are in, "Close chat" for anything else.
    private var closeTitle: String {
        item.closeLeavesRoom
            ? String(localized: "ChatsList.actions.leaveAndClose", defaultValue: "Leave and close…")
            : String(localized: "ChatsList.actions.close", defaultValue: "Close chat")
    }

    /// Our own newest message's tick (chat-list.ts `tickStatus`): sent and
    /// delivered dim, read the pair in the accent, no eye; white on the
    /// open chat's accent-filled row.
    @ViewBuilder private var deliveryStatus: some View {
        if let last = entry.lastMessage, let delivery = MessageDelivery.of(last) {
            SharedMessageDeliveryIndicator(
                delivery: delivery,
                color: subColor,
                readColor: isOpenInPane ? .white : SharedStyle.Colors.Elements.active
            )
        }
    }

    /// NOTIFY.md §3: "Draft:" and the first line, tinted, in place of the last message.
    /// One run of text, so a wrapped draft starts at the column's edge under "Draft:".
    private var draftLine: some View {
        (Text(String(localized: "ChatsList.draft", defaultValue: "Draft:"))
            .foregroundStyle(SharedStyle.Colors.Status.red)
            + Text(verbatim: " \(firstDraftLine)")
            .foregroundStyle(subColor))
            .font(SharedStyle.Fonts.rowPreview)
            .lineLimit(previewLines, reservesSpace: true)
    }

    private var hasDraft: Bool {
        Self.showsDraft(entry.draft, at: entry.draftDate, lastMessage: entry.lastMessage?.timestamp ?? 0, unread: entry.unread)
    }

    private var firstDraftLine: String {
        let trimmed = entry.draft.trimmingCharacters(in: .whitespacesAndNewlines)
        return String(trimmed.split(whereSeparator: \.isNewline).first ?? Substring(trimmed))
    }

    /// A room's join state on its name, as web colours it: refused red,
    /// cut off orange, not (yet) in grey.
    private var nameColor: Color {
        if isOpenInPane { return .white }
        guard entry.isRoom else { return SharedStyle.Colors.Text.main }
        switch entry.roomState {
        case "error": return SharedStyle.Colors.Status.red
        case "disconnected": return SharedStyle.Colors.Status.orange
        case "idle", "joining": return SharedStyle.Colors.Text.sub
        default: return SharedStyle.Colors.Text.main
        }
    }

    @ViewBuilder private var avatar: some View {
        if let peer = item.peer {
            PeerAvatarView(
                avatars: avatars, jid: peer, account: item.owner, iconSize: .chatList,
                letterSource: item.isSelfChat ? nil : displayName, isRoom: item.entry.isRoom
            )
        } else {
            SharedAvatarView(iconType: .none, iconSize: .chatList)
        }
    }

    /// A tap while a row's swipe is open shuts it; otherwise it opens the chat.
    private func tapped() {
        if isAnySwipeOpen {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) { onSwipeOpenChange(nil) }
            return
        }
        openChat()
    }

    private func openChat() {
        guard let peer = item.peer else { return }
        router.showChat(in: chatPane, owner: item.owner, peer: peer, ChatViewModel(
            appEnv: env,
            owner: item.owner,
            peer: peer,
            entry: entry,
            displayName: displayName
        ))
    }
}

// MARK: - The last message

private extension ChatListRow {
    /// From the row's edge to the text's: the rule under a row starts there.
    static let ruleInset = SharedStyle.Space.x16 + SharedListRowIconSize.chatList.size + SharedStyle.Space.x12

    /// The newest message's words and their spoken form, worked out once
    /// per draw from one `ChatMessagePreview.parts`.
    struct Preview {
        let words: Text
        let spoken: String

        init(entry: ChatEntry) {
            guard entry.lastMessage != nil else {
                let none = String(localized: .chatsListLastMsgNoMessages)
                (words, spoken) = (Text(none), none)
                return
            }
            if entry.lastMessage?.content?.type == .subscriptionRequest {
                let request = String(localized: "Push.contactRequest", defaultValue: "Wants to be your contact")
                (words, spoken) = (Text(request), request)
                return
            }
            let text = ChatMessagePreview.text(for: entry, limit: 140)
            spoken = text.isEmpty ? String(localized: .chatsListLastMsgMessage) : text
            let parts = ChatMessagePreview.parts(for: entry, limit: 140)
            guard parts.kind != nil || !parts.words.isEmpty else {
                words = Text(spoken)
                return
            }
            // "You: ", a forward's arrow, the file's glyph, then the words, in one run so the glyphs wrap with them
            var line = Text(verbatim: parts.lead.isEmpty ? "" : "\(parts.lead): ")
            if parts.forwarded {
                line = line + Text(Image(systemName: "arrowshape.turn.up.right")) + Text(verbatim: " ")
            }
            if let kind = parts.kind {
                line = line + Text(Image(systemName: kind.symbol)) + Text(verbatim: " ")
            }
            words = line + Text(verbatim: parts.words)
        }
    }

    /// their request to be a contact, still the last thing in the chat: in the accent, with its own mark
    var isContactRequest: Bool {
        entry.lastMessage?.content?.type == .subscriptionRequest
    }

    /// before the words: a request's mark, or an open lock on the one message that went unencrypted
    var leadingMark: Text {
        if isContactRequest {
            return Text(Image(systemName: "person.badge.plus")) + Text(verbatim: " ")
        }
        guard let last = entry.lastMessage, !last.retracted, last.call == nil, !last.isEncrypted else {
            return Text(verbatim: "")
        }
        return Text(Image(systemName: "lock.open"))
            .foregroundStyle(isOpenInPane ? subColor : SharedStyle.Colors.Elements.inactive)
            .accessibilityLabel(String(localized: .chatsListStatusEncryptionPlaintext))
            + Text(verbatim: " ")
    }
}

// MARK: - The open chat's mark
private extension ChatListRow {
    /// A pinned chat's faint tint of the accent; the chat open in the wide
    /// window's pane filled with it, white on it, as Telegram for macOS
    /// marks the open chat; the list's ground otherwise.
    var rowBackground: some View {
        ZStack {
            SharedStyle.Colors.Background.light
            if isOpenInPane {
                RoundedRectangle(cornerRadius: SharedStyle.CornerRadius.default)
                    .fill(SharedStyle.Colors.Elements.activeFill)
                    .padding(.horizontal, SharedStyle.Space.x4)
            } else if entry.pinned > 0 {
                SharedStyle.Colors.Elements.active.opacity(0.06)
            }
        }
    }

    /// The secondary text: grey, or white over the open chat's fill.
    var subColor: Color {
        isOpenInPane ? .white.opacity(0.8) : SharedStyle.Colors.Text.sub
    }

    var isOpenInPane: Bool {
        guard let chatPane, let peer = item.peer else { return false }
        return chatPane.isShowing(owner: item.owner, peer: peer)
    }
}

// MARK: - Swipes

extension ChatListRow {
    /// Dragged to the right: Read while anything is unread, else Unread (what
    /// a full swipe does, as in Mail), and Pin / Unpin.
    var leadingActions: [ChatListSwipeAction] {
        var actions: [ChatListSwipeAction] = []
        if let onMarkRead {
            actions.append(ChatListSwipeAction(
                id: "read",
                title: String(localized: "ChatsList.swipe.read", defaultValue: "Read"),
                systemImage: "checkmark.message.fill",
                tint: SharedStyle.Colors.Elements.active,
                action: onMarkRead
            ))
        } else if let onMarkUnread {
            actions.append(ChatListSwipeAction(
                id: "unread",
                title: String(localized: "ChatsList.swipe.unread", defaultValue: "Unread"),
                systemImage: "message.badge.fill",
                tint: SharedStyle.Colors.Elements.active,
                action: onMarkUnread
            ))
        }
        let pinned = entry.pinned > 0
        actions.append(ChatListSwipeAction(
            id: "pin",
            title: pinned
                ? String(localized: "ChatsList.actions.unpin", defaultValue: "Unpin")
                : String(localized: "ChatsList.actions.pin", defaultValue: "Pin"),
            systemImage: pinned ? "pin.slash.fill" : "pin.fill",
            tint: SharedStyle.Colors.Status.orange,
            action: { onPin(!pinned) }
        ))
        return actions
    }

    /// Dragged to the left: Close (what a full swipe does, as before) and
    /// Mute, a menu of its spans, or Unmute. The self chat has neither.
    var trailingActions: [ChatListSwipeAction] {
        var actions: [ChatListSwipeAction] = []
        if let onClose {
            actions.append(ChatListSwipeAction(
                id: "close",
                title: item.closeLeavesRoom
                    ? String(localized: "ChatsList.swipe.leave", defaultValue: "Leave")
                    : String(localized: "ChatsList.swipe.close", defaultValue: "Close"),
                systemImage: item.closeLeavesRoom ? "rectangle.portrait.and.arrow.right" : "xmark",
                tint: SharedStyle.Colors.Status.red,
                // A room we are in asks first: the row stays while the question is up.
                removesRow: !item.closeLeavesRoom,
                action: onClose
            ))
        }
        if !item.isSelfChat {
            if isMuted {
                actions.append(ChatListSwipeAction(
                    id: "mute",
                    title: String(localized: "Chat.mute.unmute", defaultValue: "Unmute"),
                    systemImage: "bell.fill",
                    tint: SharedStyle.Colors.Elements.inactive,
                    action: onUnmute
                ))
            } else {
                actions.append(ChatListSwipeAction(
                    id: "mute",
                    title: String(localized: "Chat.mute.title", defaultValue: "Mute"),
                    systemImage: "bell.slash.fill",
                    tint: SharedStyle.Colors.Elements.inactive,
                    choices: MuteChoice.all.map { choice in
                        ChatListSwipeAction.Choice(id: choice.id, title: choice.title) { onMute(choice) }
                    }
                ))
            }
        }
        return actions
    }
}

// MARK: - Skipping unchanged rows

extension ChatListRow: @MainActor Equatable {
    /// What the row draws, for `.equatable()`: SwiftUI cannot compare the
    /// actions (closures), so a list redrawn for one row's change drew
    /// every row again. Each action is compared by whether it is there; the
    /// closures of an equal row act on the same chat. A stored property
    /// added to the row that changes what it draws belongs here too.
    static func == (lhs: ChatListRow, rhs: ChatListRow) -> Bool {
        lhs.item == rhs.item && lhs.displayName == rhs.displayName && lhs.isBlocked == rhs.isBlocked
            && lhs.swipeOpenEdge == rhs.swipeOpenEdge && lhs.isAnySwipeOpen == rhs.isAnySwipeOpen
            && lhs.swipesFromEdges == rhs.swipesFromEdges
            && lhs.avatars === rhs.avatars
            && (lhs.onBlock == nil) == (rhs.onBlock == nil) && (lhs.onUnblock == nil) == (rhs.onUnblock == nil)
            && (lhs.onClose == nil) == (rhs.onClose == nil) && (lhs.onMarkRead == nil) == (rhs.onMarkRead == nil)
            && (lhs.onMarkUnread == nil) == (rhs.onMarkUnread == nil)
            && (lhs.onAcceptInvite == nil) == (rhs.onAcceptInvite == nil) && (lhs.onDeclineInvite == nil) == (rhs.onDeclineInvite == nil)
    }
}

extension ChatListRow {
    /// the second of the row's three lines, the last message taking one
    @ViewBuilder private var strangerAddressLine: some View {
        if let address = strangerAddress {
            StrangerAddress(address: address, font: SharedStyle.Fonts.rowPreview)
        }
    }

    private var previewLines: Int {
        SharedStyle.ChatList.previewLines - (strangerAddress == nil ? 0 : 1)
    }

    /// the address under a stranger's own name; none behind a gateway, whose mark is on the picture
    private var strangerAddress: String? {
        guard let address = entry.strangerAddress, address != displayName,
              GatewayDomains.shared.knownNetwork(of: address, acc: item.owner.rawValue) == nil
        else { return nil }
        return address
    }

    /// Whether the row shows its draft (anotherim-js state/drafts.ts
    /// `draftShown`): there are words, newer than the last message (in
    /// microseconds, 0 for none) -- one that came after the draft is the
    /// news -- and nothing is unread, an unread message being newer than
    /// any words typed into the open chat whatever the stamps say. A draft
    /// with no stamp is older than any message.
    nonisolated static func showsDraft(_ draft: String, at: Date?, lastMessage: Int64, unread: Int) -> Bool {
        guard !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, unread <= 0 else { return false }
        guard lastMessage > 0 else { return true }
        guard let at else { return false }
        return at.timeIntervalSince1970 * 1_000_000 >= Double(lastMessage)
    }
}
