import SwiftUI
import UIKit

/// One message's row: the sender's picture in the gutter at the foot of a run, the bubble at its side (or a
/// logged call), the failed line, and selection's circle at the row's far end. A leftward swipe anywhere on the
/// row answers it, the whole row riding with the finger (style guide 4б); a long press on the bubble lifts it
/// with its menu (4в8); in selection mode a tap anywhere picks it.
struct ChatMessageRow: View {
    let context: ChatRowContext
    private let model: ChatBubbleModel
    private let canSwipe: Bool
    private let canRetry: Bool

    @State private var pull: CGFloat = 0
    @State private var isArmed = false
    /// the bubble's size, kept off the view's state: read at a long press, never redrawing the row
    @State private var bubbleSize = ChatSizeBox()

    init(container: ChatMessageContainerItem, context: ChatRowContext) {
        self.context = context
        model = ChatBubbleModel(container)
        let message = container.message
        canSwipe = container.config.selection == .off && message.call == nil && context.canReply(message)
        canRetry = context.canRetry(message)
    }

    private var message: TackyMessage { model.message }
    private var config: ChatMessageContainerItem.Config { model.container.config }
    private var isOwn: Bool { model.isOwn }
    private var isSelecting: Bool { config.selection != .off }

    var body: some View {
        HStack(alignment: .bottom, spacing: SharedStyle.Space.x4) {
            if isOwn {
                Spacer(minLength: 0)
            } else {
                gutter
            }
            column
            if isOwn {
                gutter
            } else {
                Spacer(minLength: 0)
            }
            ChatSelectionCircle(mark: config.selection)
        }
        .padding(.horizontal, SharedStyle.Space.x8)
        .padding(.vertical, SharedStyle.Bubble.rowPadding)
        .offset(x: ChatReplySwipeRule.offset(pull))
        .background(alignment: .trailing) {
            if canSwipe { replyArrow }
        }
        .background(config.isHighlighted ? SharedStyle.Colors.Elements.active.opacity(0.14) : .clear)
        .contentShape(Rectangle())
        .gesture(ChatReplySwipeGesture(isEnabled: canSwipe, onChanged: pulled, onEnded: released))
        .modifier(ChatMacDoubleClickReply(isEnabled: canSwipe) { context.onReply(message) })
        .sensoryFeedback(.selection, trigger: isArmed) { was, now in !was && now }
        .animation(.easeOut(duration: 0.4), value: config.isHighlighted)
        .modifier(ChatSelectionTap(mark: config.selection, message: message) { context.onToggleSelection(message) })
    }

    private func pulled(_ distance: CGFloat) {
        pull = distance
        isArmed = distance >= ChatReplySwipeRule.trigger
    }

    private func released(_ answers: Bool) {
        withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
            pull = 0
            isArmed = false
        }
        if answers { context.onReply(message) }
    }
}

// MARK: - Parts

private extension ChatMessageRow {
    @ViewBuilder
    var column: some View {
        VStack(alignment: isOwn ? .trailing : .leading, spacing: SharedStyle.Space.x2) {
            if let call = message.call, context.isGroupChat {
                ChatCallLogLine(call: call, date: message.date)
            } else if let call = message.call {
                ChatBubbleWidth(isOwn: isOwn) {
                    pressable(ChatCallLogBubble(call: call, date: message.date, joinsAbove: config.joinsAbove, joinsBelow: config.joinsBelow, callBack: context.callBack))
                }
            } else {
                ChatBubbleWidth(isOwn: isOwn) {
                    pressable(ChatAuthoredBubble(bubble: ChatBubble(model: model, context: context), authors: context.authors))
                }
                if isOwn && message.isFailed && !message.retracted {
                    ChatFailedLine(message: message, canRetry: canRetry) { context.onRetry(message) }
                }
            }
        }
    }

    /// the long press lifts it with its menu; the mac's right click opens the system's
    func pressable(_ bubble: some View) -> some View {
        bubble
            .onGeometryChange(for: CGSize.self) { $0.size } action: { [bubbleSize] in bubbleSize.size = $0 }
            .gesture(ChatLongPressGesture(
                isEnabled: !isSelecting,
                size: { [bubbleSize] in bubbleSize.size },
                onPress: { context.onMenu(model.container, $0) }
            ))
            .modifier(ChatMacMenu(isOn: SharedStyle.isMac && !isSelecting) { context.menuEntries(model.container) })
            .accessibilityAction(named: String(localized: "Chat.message.menu", defaultValue: "Actions")) {
                context.onMenu(model.container, .zero)
            }
    }

    /// the sender's picture at the foot of a run, on the bubble's side; the rest of the run keeps it empty
    @ViewBuilder
    var gutter: some View {
        if config.reservesAvatarSpace {
            ZStack(alignment: .bottom) {
                if config.showsAvatar { avatar }
            }
            .frame(width: SharedStyle.Fonts.element(SharedListRowIconSize.extraSmall.size))
        }
    }

    @ViewBuilder
    var avatar: some View {
        if isOwn {
            KitAvatar(avatars: context.avatars, jid: context.owner, account: context.owner, size: .extraSmall)
        } else if context.isGroupChat {
            ChatAuthorAvatar(message: message, context: context, authors: context.authors)
        } else {
            KitAvatar(avatars: context.avatars, jid: context.chat, account: context.owner, size: .extraSmall)
        }
    }

    var replyArrow: some View {
        let progress = min(1, pull / ChatReplySwipeRule.trigger)
        return Image(systemName: "arrowshape.turn.up.left.fill")
            .font(SharedStyle.Fonts.subheadline)
            .foregroundStyle(isArmed ? SharedStyle.Colors.Elements.active : SharedStyle.Colors.Text.sub)
            .frame(width: SharedStyle.Space.x32, height: SharedStyle.Space.x32)
            .background(SharedStyle.Colors.Elements.inactive.opacity(0.12), in: Circle())
            .opacity(progress)
            .scaleEffect(0.75 + progress * 0.25)
            .padding(.trailing, SharedStyle.Space.x8)
            .accessibilityHidden(true)
    }
}

/// A room author's picture where the room shows their address, else their letters by nick; a tap their card.
private struct ChatAuthorAvatar: View {
    let message: TackyMessage
    let context: ChatRowContext
    @ObservedObject var authors: RoomAuthorsModel

    var body: some View {
        Group {
            if let jid = authors.realJID(forNick: message.nick) {
                KitAvatar(avatars: context.avatars, jid: jid, account: context.owner, size: .extraSmall, name: message.nick)
            } else if let key = authors.letterKey(forNick: message.nick) {
                SharedAvatarView(iconType: .charCircle(key), iconSize: .extraSmall, letterSource: message.nick)
            }
        }
        .onTapGesture { context.onOpenAuthor(message) }
        .accessibilityElement()
        .accessibilityLabel(String(localized: "Rooms.message.author", defaultValue: "About \(message.nick)"))
        .accessibilityAddTraits(.isButton)
    }
}

/// the bubble with its author's name and colours kept up to date; the bubble itself observes nothing
private struct ChatAuthoredBubble: View {
    let bubble: ChatBubble
    @ObservedObject var authors: RoomAuthorsModel

    var body: some View {
        var bubble = bubble
        bubble.author = ChatBubbleAuthor(bubble.model, isGroupChat: bubble.context.isGroupChat, authors: authors)
        return bubble.equatable()
    }
}

/// a size kept by reference, so writing it redraws nothing
final class ChatSizeBox {
    var size: CGSize = .zero
}

/// the system's menu on a right click on the mac, with the own menu's lines
private struct ChatMacMenu: ViewModifier {
    let isOn: Bool
    let entries: () -> [KitMenuEntry]

    func body(content: Content) -> some View {
        if isOn {
            content.contextMenu { KitSystemMenu(entries: entries()) }
        } else {
            content
        }
    }
}

// MARK: - Selection

/// Selection mode's circle at the row's far end; a row that cannot be picked keeps the room.
struct ChatSelectionCircle: View {
    let mark: ChatRowSelection

    var body: some View {
        let side = SharedStyle.Fonts.element(SharedStyle.Space.x24)
        switch mark {
        case .off:
            EmptyView()

        case .unavailable:
            Color.clear.frame(width: side, height: side)

        case .picked, .unpicked:
            Image(systemName: mark == .picked ? "checkmark.circle.fill" : "circle")
                .resizable()
                .foregroundStyle(mark == .picked ? SharedStyle.Colors.Elements.active : SharedStyle.Colors.Elements.inactive)
                .frame(width: side, height: side)
                .padding(.bottom, SharedStyle.Space.x6)
                .accessibilityHidden(true)
        }
    }
}

/// In selection mode a tap anywhere on a row picks or unpicks it, and nothing under it opens.
struct ChatSelectionTap: ViewModifier {
    let mark: ChatRowSelection
    let message: TackyMessage
    let action: () -> Void

    func body(content: Content) -> some View {
        content.overlay {
            if mark != .off {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if mark != .unavailable { action() }
                    }
                    .accessibilityElement()
                    .accessibilityLabel(ChatMessagePreview.text(for: message))
                    .accessibilityAddTraits(mark == .picked ? [.isButton, .isSelected] : .isButton)
                    .accessibilityIdentifier("chat.selection.row")
            }
        }
    }
}

extension ChatMessageRow {
    /// The wash across a picked row (or one that mentions us in a group), drawn by the list's cell so it fills the
    /// cell's whole height: the cell is measured up to the next whole point, and two picked rows meet with no
    /// line between them.
    static func wash(_ container: ChatMessageContainerItem, isGroupChat: Bool) -> Color {
        if container.config.selection == .picked { return SharedStyle.Colors.Elements.active.opacity(0.05) }
        if isGroupChat && container.message.mentionsMe { return SharedStyle.Colors.Elements.active.opacity(0.06) }
        return .clear
    }
}
