import SwiftUI
import UIKit

// MARK: - The lines

extension ChatMessageRow {
    /// The message's own menu (style guide 4в8), built only when it opens: the reactions, our message's views,
    /// then the acts, the destructive ones last.
    var menuEntries: [KitMenuEntry] {
        var entries: [KitMenuEntry] = []
        if canReact {
            let mine = Set($container.reactionKinds.filter(\.mine).map(\.emoji))
            entries.append(.custom("reactions", AnyView(ChatMenuReactions(mine: mine, onReact: onReact, onMore: onMoreReactions))))
        }
        // our message, in a room or a 1:1 chat: how many read it and a few faces; none with no reader
        if isOwn, !config.readBy.isEmpty {
            entries.append(.custom("views", AnyView(ChatMenuViews(readBy: config.readBy, authors: authors, avatars: avatars, owner: owner, action: onShowReaders))))
        }
        if !entries.isEmpty {
            entries.append(.separator("head"))
        }
        if canReply {
            entries.append(item("reply", String(localized: .chatMessageActionsReply), "arrowshape.turn.up.left", onReply))
        }
        if isGroupChat, !isOwn, !message.nick.isEmpty {
            entries.append(item("mention", String(localized: "Rooms.message.mention", defaultValue: "Mention"), "at", onMention))
            if offersPrivateMessage {
                entries.append(item("private", String(localized: "Rooms.message.private", defaultValue: "Message privately"), "bubble.left", onMessagePrivately))
            }
            entries.append(item("author", String(localized: "Rooms.message.author", defaultValue: "About \(message.nick)"), "person.crop.circle", onOpenAuthor))
        }
        if canRetry {
            // why it failed, in the words of whatever refused it
            if !message.error.isEmpty {
                entries.append(.note("error", message.error))
            }
            entries.append(item("retry", String(localized: .chatMessageActionsRetry), "paperplane.fill", onRetry))
        }
        if allowsPlaintextFallback {
            entries.append(item(
                "plaintext", String(localized: "Chat.message.actions.sendUnencrypted", defaultValue: "Send without encryption"), "lock.open", onPlaintextFallback
            ))
        }
        if canEdit {
            entries.append(item("edit", editTitle, "pencil", onEdit))
        }
        if message.hasHistory {
            entries.append(item("history", String(localized: "Chat.message.actions.history", defaultValue: "Edit history"), "clock.arrow.circlepath", onShowHistory))
        }
        if !message.retracted, !message.body.isEmpty {
            entries.append(item("copy", String(localized: .chatMessageActionsCopy), "document.on.document", onCopy))
        }
        if canForward {
            entries.append(item("forward", String(localized: "Chat.message.actions.forward", defaultValue: "Forward…"), "arrowshape.turn.up.right", onForward))
        }
        entries += fileEntries()
        if ChatSelectionModel.isSelectable(message) {
            entries.append(item("select", String(localized: "Chat.message.actions.select", defaultValue: "Select"), "checkmark.circle", onToggleSelection))
        }
        entries += pinEntries
        entries.append(item(
            "xml", String(localized: "Chat.message.actions.viewXML", defaultValue: "View XML"), "chevron.left.forwardslash.chevron.right", onViewXML
        ))
        if canRetract || canDeleteForMe {
            entries.append(.separator("delete"))
            entries.append(item("delete", String(localized: "Chat.message.actions.delete", defaultValue: "Delete"), "trash", role: .destructive, onDelete))
        }
        if offersModeration {
            entries.append(.separator("moderate"))
            entries.append(item(
                "moderate", String(localized: "Rooms.message.moderate", defaultValue: "Delete for everyone"), "trash.slash", role: .destructive, onModerate
            ))
        }
        if canReport {
            entries.append(.separator("report"))
            entries.append(item("report", String(localized: "Report.action", defaultValue: "Report…"), "exclamationmark.bubble", onReport))
        }
        return entries
    }

    /// Pin for this account, for both or everyone where the chat shares pins, and the matching Unpins.
    private var pinEntries: [KitMenuEntry] {
        guard pins.canPin else { return [] }
        var entries: [KitMenuEntry] = []
        let pinTitle = String(localized: "ChatsList.actions.pin", defaultValue: "Pin")
        let sharedTitle = ChatPinWords.pinShared(forEveryone: pins.forEveryone)
        if !pins.mine, !pins.shared, pins.canShare {
            entries.append(.item(KitMenuItem(id: "pin", title: pinTitle, systemImage: "pin", children: [
                item("pin.me", String(localized: "Chat.pins.pinForMe", defaultValue: "Pin for me"), nil) { onPin(false) },
                item("pin.shared", sharedTitle, nil) { onPin(true) }
            ])))
        } else if !pins.mine, !pins.shared {
            entries.append(item("pin", pinTitle, "pin") { onPin(false) })
        }
        if pins.mine {
            let title = pins.shared || pins.canShare
                ? String(localized: "Chat.pins.unpinForMe", defaultValue: "Unpin for me")
                : String(localized: "ChatsList.actions.unpin", defaultValue: "Unpin")
            entries.append(item("unpin.me", title, "pin.slash") { onUnpin(false) })
        }
        if pins.shared, pins.canShare {
            entries.append(item("unpin.shared", ChatPinWords.unpinShared(forEveryone: pins.forEveryone), "pin.slash") { onUnpin(true) })
        }
        if pins.mine, !pins.shared, pins.canShare {
            entries.append(item("pin.shared", sharedTitle, "pin") { onPin(true) })
        }
        return entries
    }

    private func item(
        _ id: String, _ title: String, _ systemImage: String?, role: KitMenuItem.Role = .normal, _ action: @escaping () -> Void
    ) -> KitMenuEntry {
        .item(KitMenuItem(id: id, title: title, systemImage: systemImage, role: role, action: action))
    }

    /// read from the authors model, so a demotion takes the line off rows already drawn
    private var offersModeration: Bool {
        guard isGroupChat else { return canModerate }
        return authors.canModerate && !isOwn && !message.retracted && message.call == nil
    }

    private var offersPrivateMessage: Bool {
        isGroupChat ? authors.realJID(forNick: message.nick) != nil : canMessagePrivately
    }

    /// a file's words are its caption: "Edit caption", or "Add caption" with none
    private var editTitle: String {
        guard message.isCaptioned else { return String(localized: .chatMessageActionsEdit) }
        return message.body.isEmpty
            ? String(localized: "Chat.message.actions.addCaption", defaultValue: "Add caption")
            : String(localized: "Chat.message.actions.editCaption", defaultValue: "Edit caption")
    }
}

// MARK: - Custom lines

/// The menu's first line: the quick reactions, ours marked, and "+" for the picker; a pick closes the menu.
struct ChatMenuReactions: View {
    let mine: Set<String>
    let onReact: (String) -> Void
    let onMore: () -> Void

    @Environment(\.kitMenuDismiss) private var dismiss

    var body: some View {
        HStack(spacing: 0) {
            ForEach(ChatReactionCatalog.quick, id: \.self) { emoji in
                Button {
                    dismiss()
                    onReact(emoji)
                } label: {
                    Text(emoji)
                        .font(SharedStyle.Fonts.title2)
                        .frame(maxWidth: .infinity, minHeight: SharedStyle.Size.hitTarget)
                        .background {
                            if mine.contains(emoji) {
                                Circle().fill(SharedStyle.Colors.Elements.active.opacity(0.18))
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(emoji)
                .accessibilityAddTraits(mine.contains(emoji) ? .isSelected : [])
            }
            Button {
                dismiss()
                onMore()
            } label: {
                Image(systemName: "plus")
                    .font(SharedStyle.Fonts.body.weight(.semibold))
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                    .frame(maxWidth: .infinity, minHeight: SharedStyle.Size.hitTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "Chat.reactions.add", defaultValue: "Add reaction"))
        }
        .padding(.horizontal, SharedStyle.Space.x8)
    }
}

/// "N views" with a few readers' faces, our message's; a tap lists who read it. The faces are drawn when the line
/// shows, not when the menu's lines are built.
struct ChatMenuViews: View {
    let readBy: ChatReadBy
    let authors: RoomAuthorsModel
    let avatars: AvatarService
    let owner: BareJID
    let action: () -> Void

    @Environment(\.kitMenuDismiss) private var dismiss
    @Environment(\.displayScale) private var displayScale
    @Environment(\.colorScheme) private var colorScheme
    @ScaledMetric(relativeTo: .body) private var faceSide = ChatReaderFaces.side

    var body: some View {
        Button {
            dismiss()
            action()
        } label: {
            HStack(spacing: SharedStyle.Space.x12) {
                Text(readBy.views)
                    .font(SharedStyle.Fonts.body)
                    .foregroundStyle(SharedStyle.Colors.Text.main)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(uiImage: picture)
                    .renderingMode(.original)
            }
            .padding(.horizontal, SharedStyle.Space.x20)
            .frame(minHeight: SharedStyle.Size.menuRow)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(readBy.title)
    }

    private var picture: UIImage {
        let faces = readBy.faces.compactMap { ChatReaderFace.of($0, authors: authors, avatars: avatars, owner: owner) }
        return ChatReaderFaces.image(faces, side: faceSide, scale: displayScale, colorScheme: colorScheme)
    }
}

// MARK: - The long press

/// A long press on a bubble lifts it where it stands over the dimmed window, its own menu by it (style guide 4в8),
/// drawn over the whole window from the list's cell; the Mac's right click keeps the system's menu with the same
/// lines. The lines and the lifted copy are built only when it opens.
struct ChatBubbleHold<Lifted: View>: ViewModifier {
    let isEnabled: Bool
    /// ours opens from the trailing edge
    let trailing: Bool
    let entries: () -> [KitMenuEntry]
    @ViewBuilder let lifted: () -> Lifted

    @State private var place = KitWindowFrame()
    @State private var cover = KitMenuCover()

    func body(content: Content) -> some View {
        #if targetEnvironment(macCatalyst)
            content.contextMenu {
                if isEnabled { KitSystemMenu(entries: entries()) }
            }
        #else
            content
                .background(KitWindowFrameProbe(frame: place))
                .gesture(ChatHoldGesture(isEnabled: isEnabled, onHold: open))
                .onDisappear { cover.close() }
                .accessibilityAction(named: String(localized: "Chat.message.menu", defaultValue: "Actions")) {
                    if isEnabled { open() }
                }
        #endif
    }

    private func open() {
        let lines = entries()
        guard !lines.isEmpty, !cover.isOpen else { return }
        var picked: (() -> Void)?
        let deferred = lines.map { $0.deferred { picked = $0 } }
        let cover = cover
        let menu = ChatBubbleHoldCover(source: place.rect, trailing: trailing, entries: deferred, lifted: lifted()) { cover.close() }
        cover.open(menu, environment: place.environment, in: place.window) {
            KitMenuButton<EmptyView>.run(picked)
        }
    }
}

/// the bubble where it stands, untouchable, and the own menu by it
private struct ChatBubbleHoldCover<Lifted: View>: View {
    let source: CGRect
    let trailing: Bool
    let entries: [KitMenuEntry]
    let lifted: Lifted
    let onDismiss: () -> Void

    var body: some View {
        GeometryReader { geometry in
            let space = geometry.frame(in: .global)
            KitLiftOverlay(source: source.offsetBy(dx: -space.minX, dy: -space.minY), trailing: trailing, entries: entries, onDismiss: onDismiss) {
                lifted
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .ignoresSafeArea()
    }
}

/// a long press of the guide's hold that cancels the touch under it, so a bubble's link or button held for the
/// menu does not also act
private struct ChatHoldGesture: UIGestureRecognizerRepresentable {
    let isEnabled: Bool
    let onHold: () -> Void

    func makeUIGestureRecognizer(context _: Context) -> UILongPressGestureRecognizer {
        let recognizer = UILongPressGestureRecognizer()
        recognizer.minimumPressDuration = SharedStyle.Motion.hold
        recognizer.isEnabled = isEnabled
        return recognizer
    }

    func updateUIGestureRecognizer(_ recognizer: UILongPressGestureRecognizer, context _: Context) {
        recognizer.isEnabled = isEnabled
    }

    func handleUIGestureRecognizerAction(_ recognizer: UILongPressGestureRecognizer, context _: Context) {
        if recognizer.state == .began { onHold() }
    }
}
