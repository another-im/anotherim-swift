import SwiftUI

/// What a chat row draws, worked out by the list once per change, so the row compares by value and the list
/// redraws only the rows that changed.
struct ChatListRowModel: Equatable {
    let item: ChatListItem
    /// the start of today, for the time's label: a new day draws the row again
    let today: Date
    var isBlocked = false
    /// the account's server blocks: the menu offers it
    var canBlock = false
    /// the chat open in the wide window's pane: filled with the accent
    var isOpen = false
    /// drawn lifted over the dimmed list for its menu: no rule, no tint
    var isLifted = false
}

/// What a row asks of its list.
enum ChatListRowAction {
    /// the row tapped: opens the chat, or shuts the list's open swipe
    case tap
    /// held: the list lifts the row, standing at this frame in the window, with its menu
    case menu(CGRect)
    case open
    case markRead
    case markUnread
    case pin(Bool)
    case mute(MuteChoice)
    case unmute
    case notify(ChatNotifyChoice)
    case block
    case unblock
    case close
    case acceptInvite
    case declineInvite
    case acceptSecret
    case declineSecret
    case endSecret
    case deleteSecret
}

/// One chat in the list (style guide 4в10): the avatar centred, the text pinned to the top, the name with the
/// group's mark before it and the time after, two lines of the last message always kept, the marks at their end,
/// a rule from where the text starts. Swiped sideways it shows its actions; held, its menu.
struct ChatListRow: View {
    /// not observed: the picture observes its own pair
    let avatars: AvatarService
    let model: ChatListRowModel
    var swipeEdge: KitSwipe.Edge?
    var onSwipeOpenChange: (KitSwipe.Edge?) -> Void = { _ in }
    let onAction: (ChatListRowAction) -> Void

    /// where the row stands in the window, read only when it is held
    @State private var place = KitWindowFrame()
    @State private var press: CGFloat = 1

    /// not a scaled metric: the row reads nothing from the environment it draws by, so `==` alone decides
    /// whether it is drawn again
    private var markSlot: CGFloat {
        SharedStyle.scaled(SharedStyle.Size.markSlot, relativeTo: .caption1)
    }

    var item: ChatListItem { model.item }
    var entry: ChatEntry { model.item.entry }

    var body: some View {
        KitSwipeRow(
            leading: leadingActions,
            trailing: trailingActions,
            openEdge: swipeEdge,
            onOpenChange: onSwipeOpenChange
        ) {
            Button {
                onAction(.tap)
            } label: {
                content
            }
            .buttonStyle(KitRowButtonStyle())
            #if targetEnvironment(macCatalyst)
                .background(KitWindowFrameProbe(frame: place))
                .contextMenu {
                    if let status = RoomPresentation.rowStatusLine(entry) {
                        Section(status) {}
                    }
                    KitSystemMenu(entries: menuEntries)
                }
            #else
                .kitHoldPress(press)
                .background(KitHoldAnchor(
                    frame: place, onHold: { onAction(.menu(place.rect)) },
                    onPress: { press = $0 ? KitHoldPress.scale(width: place.rect.width) : 1 }
                ))
            #endif
        }
        .accessibilityActions {
            ForEach(accessibilityItems) { item in
                Button(item.title) { item.action?() }
            }
        }
    }

    private var content: some View {
        HStack(spacing: SharedStyle.Space.x12) {
            avatar
            VStack(alignment: .leading, spacing: SharedStyle.Space.x2) {
                titleLine
                if let address = strangerAddress ?? invitedRoomAddress {
                    Text(verbatim: address)
                        .font(SharedStyle.Fonts.rowPreview)
                        .foregroundStyle(subColor)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                if entry.invited {
                    questionLine(
                        String(localized: "Rooms.invite.title", defaultValue: "Group invitation"),
                        accept: (String(localized: "Rooms.invite.accept", defaultValue: "Join"), .acceptInvite),
                        decline: (String(localized: "Rooms.invite.decline", defaultValue: "Decline"), .declineInvite)
                    )
                } else if entry.isAskingSecret {
                    questionLine(SecretWords.title, accept: (SecretWords.accept, .acceptSecret), decline: (SecretWords.decline, .declineSecret))
                } else {
                    HStack(alignment: .top, spacing: SharedStyle.Space.x8) {
                        preview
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
        .background(ground)
        .overlay(alignment: .bottom) {
            if !model.isOpen, !model.isLifted {
                KitRowSeparator(leadingInset: Self.textInset)
            }
        }
        .contentShape(Rectangle())
    }

    /// where the words start: the rule under the row starts there too
    static var textInset: CGFloat {
        SharedStyle.Space.x16 + SharedStyle.Fonts.element(SharedListRowIconSize.chatList.size) + SharedStyle.Space.x12
    }

    @ViewBuilder private var avatar: some View {
        if let peer = item.peer {
            KitAvatar(avatars: avatars, jid: peer, account: item.owner, size: .chatList, name: item.isSelfChat ? nil : item.displayName, isRoom: entry.isRoom)
        } else {
            KitGlyphAvatar(systemImage: "bubble.left", seed: item.id, size: .chatList)
        }
    }

    private var titleLine: some View {
        HStack(alignment: .firstTextBaseline, spacing: SharedStyle.Space.x6) {
            if entry.isRoom {
                Image(systemName: "person.2.fill")
                    .font(SharedStyle.Fonts.caption2)
                    .foregroundStyle(subColor)
                    .frame(width: markSlot)
                    .accessibilityLabel(String(localized: "ChatsList.group", defaultValue: "Group"))
            }
            if entry.isSecret {
                Image(systemName: "lock.fill")
                    .font(SharedStyle.Fonts.caption2)
                    .foregroundStyle(model.isOpen ? .white : SharedStyle.Colors.Status.green)
                    .frame(width: markSlot)
                    .accessibilityLabel(SecretWords.title)
            }
            if let address = unnamedInviteAddress {
                Text(verbatim: address)
                    .font(SharedStyle.Fonts.rowPreview)
                    .foregroundStyle(subColor)
                    .lineLimit(1)
                    .truncationMode(.middle)
            } else {
                Text(item.displayName)
                    .font(SharedStyle.Fonts.rowTitle)
                    .foregroundStyle(nameColor)
                    .italic(entry.isRoom && entry.roomState == "joining")
                    .lineLimit(1)
            }
            Spacer(minLength: SharedStyle.Space.x8)
            if let last = entry.lastMessage, let delivery = MessageDelivery.of(last) {
                SharedMessageDeliveryIndicator(
                    delivery: delivery,
                    color: subColor,
                    readColor: model.isOpen ? .white : SharedStyle.Colors.Elements.active
                )
            }
            if let date = entry.lastActivityDate {
                Text(date.chatListDateString(referenceDate: model.today))
                    .font(SharedStyle.Fonts.rowDate)
                    .foregroundStyle(dateColor)
                    .fixedSize()
            }
        }
    }

    /// what waits for an answer, and the two answers: an invitation, a secret chat asked for
    private func questionLine(
        _ words: String, accept: (title: String, action: ChatListRowAction), decline: (title: String, action: ChatListRowAction)
    ) -> some View {
        let question = Text(words)
            .font(SharedStyle.Fonts.rowPreview)
            .foregroundStyle(model.isOpen ? .white : SharedStyle.Colors.Elements.active)
            .lineLimit(1)
        let agree = Button(accept.title) { onAction(accept.action) }.buttonStyle(.kitChip)
        let refuse = Button(decline.title, role: .destructive) { onAction(decline.action) }.buttonStyle(.kitChipDestructive)
        // large text or a narrow screen: the answers go under the question, then one under the other
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: SharedStyle.Space.x6) {
                question
                Spacer(minLength: SharedStyle.Space.x4)
                agree
                refuse
            }
            VStack(alignment: .leading, spacing: SharedStyle.Space.x6) {
                question
                HStack(spacing: SharedStyle.Space.x6) {
                    agree
                    refuse
                }
            }
            VStack(alignment: .leading, spacing: SharedStyle.Space.x12) {
                question
                agree
                refuse
            }
        }
    }

    /// The marks at the preview's end: blocked, the crossed bell or the level's mark, a mention, then the count (or the marked
    /// unread dot), else the pin.
    private var marks: some View {
        HStack(spacing: SharedStyle.Space.x4) {
            if model.isBlocked {
                Image(systemName: "hand.raised.fill")
                    .font(SharedStyle.Fonts.rowDate)
                    .foregroundStyle(subColor)
                    .accessibilityLabel(String(localized: "Chat.status.blocked"))
            }
            if isSilenced {
                Image(systemName: "bell.slash.fill")
                    .font(SharedStyle.Fonts.rowDate)
                    .foregroundStyle(subColor)
                    .accessibilityLabel(String(localized: "ChatsList.muted", defaultValue: "Muted"))
            } else {
                ChatRowNotifyMark(entry: entry, color: subColor)
            }
            // libtacky counts a message unread again among the mentions: the pencil is its own mark
            if entry.unreadAgain > 0 {
                KitEditedBadge(isMuted: isSilenced)
            }
            if entry.unreadMentions > entry.unreadAgain {
                KitMentionBadge(isMuted: isSilenced)
            }
            if entry.unread > 0 {
                KitCountBadge(count: UInt64(entry.unread), isMuted: isQuiet)
            } else if entry.markedUnread {
                Circle()
                    .fill(isQuiet ? SharedStyle.Colors.Elements.inactive : SharedStyle.Colors.Elements.activeFill)
                    .frame(width: SharedStyle.Space.x12, height: SharedStyle.Space.x12)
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
}

/// Drawn again only when what it draws changed: the closures act on the same chat for an equal row.
extension ChatListRow: Equatable {
    nonisolated static func == (lhs: ChatListRow, rhs: ChatListRow) -> Bool {
        lhs.model == rhs.model && lhs.swipeEdge == rhs.swipeEdge && lhs.avatars === rhs.avatars
    }
}

// MARK: - The last message

extension ChatListRow {
    /// Two lines always kept. A mark before the words (an open lock on the one message that went unencrypted,
    /// a contact request's) stands over blank room at the first line's start, so the wrapped line starts at the
    /// column's edge, under the mark (style guide 4в10).
    @ViewBuilder var preview: some View {
        if let draft = shownDraft {
            (Text(String(localized: "ChatsList.draft", defaultValue: "Draft:"))
                .foregroundStyle(SharedStyle.Colors.Status.red)
                + Text(verbatim: " \(draft)")
                .foregroundStyle(subColor))
                .font(SharedStyle.Fonts.rowPreview)
                .lineLimit(previewLineCount, reservesSpace: true)
        } else {
            ZStack(alignment: Alignment(horizontal: .leading, vertical: .firstTextBaseline)) {
                (leadingMark == nil ? previewWords : Text(markIndent) + previewWords)
                    .font(SharedStyle.Fonts.rowPreview)
                    .foregroundStyle(isContactRequest ? (model.isOpen ? .white : SharedStyle.Colors.Elements.active) : subColor)
                    .lineLimit(previewLineCount, reservesSpace: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityLabel(previewText)
                if let mark = leadingMark {
                    Image(systemName: mark.symbol)
                        .font(SharedStyle.Fonts.rowDate)
                        .foregroundStyle(mark.color)
                        .frame(width: markSlot)
                        .accessibilityLabel(mark.label)
                        .accessibilityHidden(mark.label.isEmpty)
                }
            }
        }
    }

    struct LeadingMark {
        let symbol: String
        let color: Color
        let label: String
    }

    /// their request to be a contact, still the last thing in the chat (style guide 4в18)
    var isContactRequest: Bool {
        entry.lastIsContactRequest
    }

    /// the address under a stranger's own name (style guide 4в16); none behind a gateway, whose mark is on the
    /// picture
    var strangerAddress: String? {
        guard let address = entry.strangerAddress, address != item.displayName,
              GatewayDomains.shared.knownNetwork(of: address, acc: item.owner.rawValue) == nil
        else { return nil }
        return address
    }

    /// a room we are invited to and know the name of: its address under the name, as a stranger's
    var invitedRoomAddress: String? {
        guard entry.invited, unnamedInviteAddress == nil, let address = item.peer?.rawValue, address != item.displayName else { return nil }
        return address
    }

    /// a room we are invited to that no bookmark or earlier visit named (an invite carries no name): its address
    /// alone, in the name's place, drawn as the line under a name
    var unnamedInviteAddress: String? {
        guard entry.invited, entry.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return item.peer?.rawValue ?? entry.bareJID
    }

    /// a stranger's address takes the first of the preview's lines, so the row keeps its height
    var previewLineCount: Int {
        strangerAddress == nil ? SharedStyle.ChatList.previewLines : max(1, SharedStyle.ChatList.previewLines - 1)
    }

    private var leadingMark: LeadingMark? {
        if isContactRequest {
            return LeadingMark(symbol: "person.badge.plus", color: model.isOpen ? .white : SharedStyle.Colors.Elements.active, label: "")
        }
        guard let last = entry.lastMessage, !last.retracted, last.call == nil, !last.isEncrypted else { return nil }
        return LeadingMark(symbol: "lock.open", color: model.isOpen ? subColor : SharedStyle.Colors.Elements.inactive, label: String(localized: .chatsListStatusEncryptionPlaintext))
    }

    /// blank room for the mark and the gap after it, as wide as the name's after the group's mark
    private var markIndent: Image {
        Image(size: CGSize(width: markSlot + SharedStyle.Space.x6, height: 1)) { _ in }
    }

    /// "You: ", a forward's arrow, the file's glyph, then the words, in one run so the glyphs wrap with them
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

    var previewText: String {
        guard entry.lastMessage != nil else {
            if entry.isSecret { return SecretWords.listLine(entry) }
            return String(localized: .chatsListLastMsgNoMessages)
        }
        if isContactRequest {
            return String(localized: "Push.contactRequest", defaultValue: "Wants to be your contact")
        }
        let text = ChatMessagePreview.text(for: entry, limit: 140)
        return text.isEmpty ? String(localized: .chatsListLastMsgMessage) : text
    }

    private var shownDraft: String? {
        let words = entry.draft
        guard Self.showsDraft(words, at: entry.draftDate, lastMessage: entry.lastMessage?.timestamp ?? 0, unread: entry.unread) else { return nil }
        let trimmed = words.trimmingCharacters(in: .whitespacesAndNewlines)
        return String(trimmed.split(whereSeparator: \.isNewline).first ?? Substring(trimmed))
    }

    /// Whether the row shows its draft (anotherim-js state/drafts.ts `draftShown`): there are words, newer than
    /// the last message (in microseconds, 0 for none) -- one that came after the draft is the news -- and nothing
    /// is unread, an unread message being newer than any words typed into the open chat whatever the stamps say.
    /// A draft with no stamp is older than any message.
    nonisolated static func showsDraft(_ draft: String, at: Date?, lastMessage: Int64, unread: Int) -> Bool {
        guard !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, unread <= 0 else { return false }
        guard lastMessage > 0 else { return true }
        guard let at else { return false }
        return at.timeIntervalSince1970 * 1_000_000 >= Double(lastMessage)
    }
}

// MARK: - Colours

extension ChatListRow {
    /// the count, the dot and the time pale: any mute, a room's mentions only too
    var isQuiet: Bool {
        entry.isMuted()
    }

    /// the crossed bell, Unmute and a pale "@": a room only when silenced outright, mentions only being its default
    var isSilenced: Bool {
        roomLevel.map { $0 == .none } ?? entry.isMuted()
    }

    var roomLevel: RoomPresentation.NotificationMode? {
        entry.isRoom ? RoomPresentation.NotificationMode(entry: entry) : nil
    }

    var subColor: Color {
        model.isOpen ? .white.opacity(0.8) : SharedStyle.Colors.Text.sub
    }

    private var dateColor: Color {
        if model.isOpen { return subColor }
        return (entry.unread > 0 || entry.markedUnread) && !isQuiet ? SharedStyle.Colors.Elements.active : SharedStyle.Colors.Text.sub
    }

    /// a room's join state on its name, as web colours it: refused red, cut off orange, not (yet) in grey
    private var nameColor: Color {
        if model.isOpen { return .white }
        guard entry.isRoom else { return SharedStyle.Colors.Text.main }
        switch entry.roomState {
        case "error": return SharedStyle.Colors.Status.red
        case "disconnected": return SharedStyle.Colors.Status.orange
        case "idle", "joining": return SharedStyle.Colors.Text.sub
        default: return SharedStyle.Colors.Text.main
        }
    }

    /// the open chat filled with the accent, a pinned one faintly tinted, the list's ground under the rest so a
    /// swiped row covers its buttons
    @ViewBuilder private var ground: some View {
        if model.isOpen {
            ZStack {
                SharedStyle.Colors.Background.light
                // a pinned row keeps its tint round the accent, as the pinned rows beside it have
                if entry.pinned > 0 { SharedStyle.Colors.Elements.active.opacity(0.06) }
                RoundedRectangle(cornerRadius: SharedStyle.Radius.medium, style: .continuous)
                    .fill(SharedStyle.Colors.Elements.activeFill)
                    .padding(.horizontal, SharedStyle.Space.x4)
            }
        } else if model.isLifted {
            Color(.secondarySystemGroupedBackground)
        } else if entry.pinned > 0 {
            ZStack {
                SharedStyle.Colors.Background.light
                SharedStyle.Colors.Elements.active.opacity(0.06)
            }
        } else {
            SharedStyle.Colors.Background.light
        }
    }
}
