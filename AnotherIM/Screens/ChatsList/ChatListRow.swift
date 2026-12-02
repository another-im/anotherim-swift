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
    /// the chat's draft as the account's sync store holds it
    var draft: SyncValue?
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
    /// the tabs swipe across the list: the row moves only from the edges
    var swipesFromEdges = false
    var onSwipeOpenChange: (ChatListSwipe.Edge?) -> Void = { _ in }
    var onAcceptInvite: (() -> Void)?
    var onDeclineInvite: (() -> Void)?

    /// the width a line's leading mark stands in, so the group's mark and the lock stand one under the other
    @ScaledMetric(relativeTo: .caption) private var markSlot: CGFloat = 18

    private var entry: ChatEntry { item.entry }
    /// The dimmed count and time: any mute, a room's mentions only too (anotherim-js `isMuted`).
    private var isMuted: Bool {
        entry.isMuted()
    }
    /// The crossed bell and Unmute: muted beyond what the chat starts with (`isMutedByUser`).
    private var isMutedByUser: Bool {
        entry.isMutedByUser()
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
    private var row: some View {
        HStack(spacing: SharedStyle.Space.x12) {
            avatar

            VStack(alignment: .leading, spacing: SharedStyle.Space.x2) {
                HStack(alignment: .firstTextBaseline, spacing: SharedStyle.Space.x6) {
                    if entry.isRoom {
                        Image(systemName: "person.2.fill")
                            .font(SharedStyle.Fonts.caption2)
                            .foregroundStyle(subColor)
                            .frame(width: markSlot)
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
                .padding(.leading, SharedStyle.Space.x16 + SharedListRowIconSize.chatList.size + SharedStyle.Space.x12)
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

            if isMutedByUser {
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

    /// The last message, up to two lines; only a message
    /// that went unencrypted says so (an open lock), as everything else is
    /// sealed. A file is its kind's glyph and its word or caption, as
    /// anotherim-js draws it, never its picture.
    private var previewLine: some View {
        // the mark stands over the first line's indent, so the next line starts under the mark
        ZStack(alignment: Alignment(horizontal: .leading, vertical: .firstTextBaseline)) {
            (hasLeadingMark ? Text(markIndent) + previewWords : previewWords)
                .foregroundStyle(isContactRequest ? (isOpenInPane ? .white : SharedStyle.Colors.Elements.active) : subColor)
                .font(SharedStyle.Fonts.rowPreview)
                .lineLimit(previewLines, reservesSpace: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityLabel(previewText)
            encryptionStatusView
        }
    }

    /// blank room for the leading mark and the gap after it, as wide as the name's after the group's mark
    private var markIndent: Image {
        Image(size: CGSize(width: markSlot + SharedStyle.Space.x6, height: 1)) { _ in }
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
    private var draftLine: some View {
        HStack(spacing: SharedStyle.Space.x4) {
            Text(String(localized: "ChatsList.draft", defaultValue: "Draft:"))
                .foregroundStyle(SharedStyle.Colors.Status.red)
            Text(firstDraftLine)
                .foregroundStyle(subColor)
        }
        .font(SharedStyle.Fonts.rowPreview)
        .lineLimit(previewLines, reservesSpace: true)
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
    /// The parts in one run of text, so the glyphs wrap with the words:
    /// "You: ", a forward's arrow, the file's glyph, then the words.
    /// their request to be a contact, still the last thing in the chat: in the accent, with its own mark
    var isContactRequest: Bool {
        entry.lastMessage?.content?.type == .subscriptionRequest
    }

    var hasLeadingMark: Bool {
        if isContactRequest { return true }
        guard let last = entry.lastMessage else { return false }
        return !last.retracted && last.call == nil && !last.isEncrypted
    }

    /// before the words: a request's mark, or an open lock on the one message that went unencrypted
    @ViewBuilder var encryptionStatusView: some View {
        if isContactRequest {
            Image(systemName: "person.badge.plus")
                .font(SharedStyle.Fonts.rowDate)
                .foregroundStyle(isOpenInPane ? .white : SharedStyle.Colors.Elements.active)
                .frame(width: markSlot)
                .accessibilityHidden(true)
        } else if hasLeadingMark {
            Image(systemName: "lock.open")
                .font(SharedStyle.Fonts.rowDate)
                .foregroundStyle(isOpenInPane ? subColor : SharedStyle.Colors.Elements.inactive)
                .frame(width: markSlot)
                .accessibilityLabel(String(localized: .chatsListStatusEncryptionPlaintext))
        }
    }

    var previewWords: Text {
        guard entry.lastMessage != nil, !isContactRequest else { return Text(previewText) }
        let parts = ChatMessagePreview.parts(for: entry, limit: 140)
        guard parts.kind != nil || !parts.words.isEmpty else { return Text(previewText) }
        var line = Text(verbatim: parts.lead.isEmpty ? "" : "\(parts.lead): ")
        if parts.forwarded {
            line = line + Text(Image(systemName: "arrowshape.turn.up.right")) + Text(verbatim: " ")
        }
        if let kind = parts.kind {
            line = line + Text(Image(systemName: kind.symbol)) + Text(verbatim: " ")
        }
        return line + Text(verbatim: parts.words)
    }

    /// The preview said in words, as VoiceOver reads it.
    var previewText: String {
        guard entry.lastMessage != nil else {
            return String(localized: .chatsListLastMsgNoMessages)
        }
        if isContactRequest {
            return String(localized: "Push.contactRequest", defaultValue: "Wants to be your contact")
        }
        let text = ChatMessagePreview.text(for: entry, limit: 140)
        return text.isEmpty ? String(localized: .chatsListLastMsgMessage) : text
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
            if isMutedByUser {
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
        lhs.item == rhs.item && lhs.draft == rhs.draft && lhs.displayName == rhs.displayName && lhs.isBlocked == rhs.isBlocked
            && lhs.swipeOpenEdge == rhs.swipeOpenEdge && lhs.isAnySwipeOpen == rhs.isAnySwipeOpen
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

    private var hasDraft: Bool {
        Self.showsDraft(draftWords, at: draft.flatMap { DraftSync.date(fromStamp: String($0.stamp)) }, lastMessage: entry.lastMessage?.timestamp ?? 0, unread: entry.unread)
    }

    private var draftWords: String {
        ChatDrafts.words(draft)
    }

    private var firstDraftLine: String {
        let trimmed = draftWords.trimmingCharacters(in: .whitespacesAndNewlines)
        return String(trimmed.split(whereSeparator: \.isNewline).first ?? Substring(trimmed))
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
