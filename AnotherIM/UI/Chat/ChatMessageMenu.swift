import SwiftUI
import UIKit

// MARK: - The lines

extension ChatMessageRow {
    /// The message's own menu (style guide 4в8), built only when it opens, in anotherim-js's order (chat-actions.ts):
    /// the reactions, a piece of their own over the message; Reply, Forward…, Edit, Copy, Pin, Select; the files; the rare ones; Delete; our message's views
    /// last. Each group only where it applies.
    var menuEntries: [KitMenuEntry] {
        if isOwn, message.isFailed, !message.retracted { return failedEntries }
        var entries: [KitMenuEntry] = []
        if canReact {
            let mine = Set($container.reactionKinds.filter(\.mine).map(\.emoji))
            let preferences = emoji ?? EmojiPreferences { nil }
            entries.append(.bar("reactions", AnyView(ChatMenuReactions(mine: mine, preferences: preferences, onReact: onReact))))
        }
        if canReply {
            entries.append(item("reply", String(localized: .chatMessageActionsReply), "arrowshape.turn.up.left", onReply))
        }
        if canForward {
            entries.append(item("forward", String(localized: "Chat.message.actions.forward", defaultValue: "Forward…"), "arrowshape.turn.up.right", onForward))
        }
        if canEdit {
            entries.append(item("edit", editTitle, "pencil", onEdit))
        }
        entries += copyEntries
        entries += pinEntries
        if ChatSelectionModel.isSelectable(message) {
            entries.append(item("select", String(localized: "Chat.message.actions.select", defaultValue: "Select"), "checkmark.circle", onToggleSelection))
        }
        // the file's Delete from cache goes with the rare ones, as in js
        let files = fileEntries()
        let uncache = files.filter { $0.id == "file.remove" }
        entries += group("files", files.filter { $0.id != "file.remove" })
        var rare: [KitMenuEntry] = []
        if message.hasHistory {
            rare.append(item("history", String(localized: "Chat.message.actions.history", defaultValue: "Edit history"), "clock.arrow.circlepath", onShowHistory))
        }
        rare += uncache
        rare.append(item(
            "xml", String(localized: "Chat.message.actions.viewXML", defaultValue: "View XML"), "chevron.left.forwardslash.chevron.right", onViewXML
        ))
        // not in js's menu; kept beside View XML
        if canReport {
            rare.append(item("report", String(localized: "Report.action", defaultValue: "Report…"), "exclamationmark.bubble", onReport))
        }
        entries += group("rare", rare)
        entries += group("hide", hideEntries)
        // one line: ours, or another's in a room we moderate, asks for everyone or this device; the rest go from here only
        if canRetract || offersModeration {
            entries.append(.separator("delete"))
            entries.append(item("delete", String(localized: "Chat.message.actions.deleteChoice", defaultValue: "Delete…"), "trash", role: .destructive, onDelete))
        } else if canDeleteForMe {
            entries.append(.separator("delete"))
            entries.append(item(
                "delete", String(localized: "Chat.message.actions.deleteLocally", defaultValue: "Delete locally"), "trash", role: .destructive, onDelete
            ))
        }
        // our message, in a room or a 1:1 chat: how many saw it and a few faces, last under a rule (room-views.ts)
        let seen = isOwn ? seenBy() : .none
        if !seen.isEmpty {
            entries.append(.separator("views"))
            entries.append(.custom("views", AnyView(ChatMenuViews(seen: seen, authors: authors, avatars: avatars, owner: owner, onOpen: onOpenReader))))
        }
        return Self.tidy(entries)
    }

    /// no rule at either end, nor two together, whichever groups were left out
    static func tidy(_ entries: [KitMenuEntry]) -> [KitMenuEntry] {
        var out: [KitMenuEntry] = []
        for entry in entries {
            if case .separator = entry, out.last.map({ if case .separator = $0 { true } else { false } }) ?? true { continue }
            out.append(entry)
        }
        if case .separator = out.last { out.removeLast() }
        return out
    }

    /// Our message that did not go out has a short menu of its own, no reactions over it (anotherim-js
    /// `failed-message`): Retry, Send without encryption…, Send as a file, Split into N messages; Edit, Copy text; View XML; Delete, at once and here only,
    /// since it never left this device. Why it failed is said under the bubble
    private var failedEntries: [KitMenuEntry] {
        var send: [KitMenuEntry] = []
        if canRetry {
            send.append(item("retry", String(localized: .chatMessageActionsRetry), "paperplane.fill", onRetry))
        }
        if allowsPlaintextFallback {
            send.append(item(
                "plaintext", String(localized: "Chat.message.actions.sendUnencrypted", defaultValue: "Send without encryption…"), "lock.open", onPlaintextFallback
            ))
        }
        if let asFile = longWays.asFile {
            send.append(item("file", ChatLongWays.fileTitle, "doc", asFile))
        }
        if longWays.parts > 0 {
            send.append(item("split", ChatLongWays.splitTitle(longWays.parts), "scissors", longWays.split))
        }
        var words: [KitMenuEntry] = []
        if canEdit {
            words.append(item("edit", editTitle, "pencil", onEdit))
        }
        if !message.body.isEmpty {
            words.append(item("copy", String(localized: "Chat.message.actions.copyText", defaultValue: "Copy text"), "document.on.document", onCopy))
        }
        let xml = item("xml", String(localized: "Chat.message.actions.viewXML", defaultValue: "View XML"), "chevron.left.forwardslash.chevron.right", onViewXML)
        var delete: [KitMenuEntry] = []
        if canDeleteForMe {
            delete.append(item("delete", String(localized: "Chat.message.actions.delete", defaultValue: "Delete"), "trash", role: .destructive, onDeleteHere))
        }
        return Self.tidy(send + group("words", words) + group("rare", [xml]) + group("delete", delete))
    }

    /// Hide messages from ‹nick›; on a hidden sender's message shown by Show, Hide and Stop hiding (hide-sender.ts)
    private var hideEntries: [KitMenuEntry] {
        switch hiding() {
        case .offer(let nick):
            return [item("hide", String(localized: "Chat.hide.from", defaultValue: "Hide messages from \(nick)"), "eye.slash") { onHide(.hide) }]

        case .shown:
            return [
                item("hide.fold", String(localized: "Chat.hide.hide", defaultValue: "Hide"), "eye.slash") { onHide(.fold) },
                item("hide.stop", String(localized: "Chat.hide.stop", defaultValue: "Stop hiding"), "person") { onHide(.stop) }
            ]

        case .none, .folded:
            return []
        }
    }

    /// a folded row's own short menu, no reactions over it: Show, Stop hiding (hide-sender.ts `hidden-message`)
    var foldedEntries: [KitMenuEntry] {
        [
            item("hide.show", String(localized: "Chat.hide.show", defaultValue: "Show"), "eye") { onHide(.show) },
            item("hide.stop", String(localized: "Chat.hide.stop", defaultValue: "Stop hiding"), "person") { onHide(.stop) }
        ]
    }

    /// a group of lines under a rule of its own; none when it is empty
    private func group(_ id: String, _ lines: [KitMenuEntry]) -> [KitMenuEntry] {
        lines.isEmpty ? [] : [.separator(id)] + lines
    }

    /// One Unpin for a pin ours to take away, the shared one asked about; else Pin, or "Pin…" with Pin for me and for
    /// both or everyone where the chat shares pins (anotherim-js pinned-bar.ts)
    private var pinEntries: [KitMenuEntry] {
        guard pins.canPin else { return [] }
        if pins.mine || (pins.shared && pins.canShare) {
            return [item("unpin", String(localized: "ChatsList.actions.unpin", defaultValue: "Unpin"), "pin.slash", onUnpin)]
        }
        guard pins.canShare else {
            return [item("pin", String(localized: "ChatsList.actions.pin", defaultValue: "Pin"), "pin") { onPin(false) }]
        }
        return [.item(KitMenuItem(id: "pin", title: String(localized: "Chat.pins.pinChoice", defaultValue: "Pin…"), systemImage: "pin", children: [
            item("pin.me", String(localized: "Chat.pins.pinForMe", defaultValue: "Pin for me"), nil) { onPin(false) },
            item("pin.shared", ChatPinWords.pinShared(forEveryone: pins.forEveryone), nil) { onPin(true) }
        ]))]
    }

    /// Copy text, or Copy for a row without words; Copy link; Copy image (`ChatMessageCopy`)
    private var copyEntries: [KitMenuEntry] {
        let copy = ChatMessageCopy(message)
        var entries: [KitMenuEntry] = []
        if copy.text != nil {
            let title = copy.hasWords
                ? String(localized: "Chat.message.actions.copyText", defaultValue: "Copy text")
                : String(localized: .chatMessageActionsCopy)
            entries.append(item("copy", title, "document.on.document", onCopy))
        }
        if let link = copy.link {
            entries.append(item("copy.link", String(localized: "Chat.message.actions.copyLink", defaultValue: "Copy link"), "link") { ChatMessageCopy.put(link) })
        }
        if copy.image != nil {
            entries.append(item("copy.image", String(localized: "Chat.message.actions.copyImage", defaultValue: "Copy image"), "photo", onCopyImage))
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

    /// a file's words are its caption: "Edit caption", or "Add caption" with none
    private var editTitle: String {
        guard message.isCaptioned else { return String(localized: .chatMessageActionsEdit) }
        return message.body.isEmpty
            ? String(localized: "Chat.message.actions.addCaption", defaultValue: "Add caption")
            : String(localized: "Chat.message.actions.editCaption", defaultValue: "Edit caption")
    }
}

// MARK: - Custom lines

/// The menu's bar over the message (`KitMenuBar`): the quick reactions, ours marked, and a triangle down, which opens
/// every emoji under them in the bar itself, the actions making way (`ChatReactionPicker`), and turned up gives them
/// back; a pick closes the menu.
struct ChatMenuReactions: View {
    let mine: Set<String>
    let preferences: EmojiPreferences
    let onReact: (String) -> Void

    @Environment(\.kitMenuDismiss) private var dismiss
    @Environment(\.kitMenuExpand) private var expand
    @ScaledMetric(relativeTo: .title2) private var place = SharedStyle.Size.hitTarget

    var body: some View {
        VStack(spacing: 0) {
            quick
                // seven across a phone: a larger emoji is cut
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .padding(.vertical, SharedStyle.Space.x4)
            if expand.isExpanded {
                ChatReactionPicker(preferences: preferences, mine: mine, onPick: pick)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: max(SharedStyle.Size.menuWidth, place * CGFloat(ChatReactionPicker.columns) + 2 * SharedStyle.Space.x8))
    }

    /// a pick, quick or from the full list, closes the menu and reacts as the row does (`viewModel.react`)
    func pick(_ emoji: String) {
        dismiss()
        onReact(emoji)
    }

    private var quick: some View {
        HStack(spacing: 0) {
            ForEach(ChatReactionCatalog.quick, id: \.self) { emoji in
                Button {
                    pick(emoji)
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
                expand()
            } label: {
                Image(systemName: expand.isExpanded ? "arrowtriangle.up.circle.fill" : "arrowtriangle.down.circle.fill")
                    .symbolRenderingMode(.hierarchical)
                    .font(SharedStyle.Fonts.title2)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                    .frame(maxWidth: .infinity, minHeight: SharedStyle.Size.hitTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(expand.isExpanded
                ? String(localized: "Chat.reactions.less", defaultValue: "Back to actions")
                : String(localized: "Chat.reactions.add", defaultValue: "Add reaction"))
        }
        .padding(.horizontal, SharedStyle.Space.x8)
    }
}

/// "N views" with a few faces of those who saw our message, the reactors' first; a tap lists them in the menu itself,
/// the actions making way (`ChatSeenList`), and its back line gives the actions back. The faces are drawn when the line
/// shows, not when the menu's lines are built.
struct ChatMenuViews: View {
    let seen: ChatSeenBy
    let authors: RoomAuthorsModel
    let avatars: AvatarService
    let owner: BareJID
    /// a room's line: the person's card; nil in a 1:1 chat
    let onOpen: ((ChatRoomReader) -> Void)?

    @Environment(\.kitMenuExpand) private var expand
    @Environment(\.displayScale) private var displayScale
    @Environment(\.colorScheme) private var colorScheme
    @ScaledMetric(relativeTo: .body) private var faceSide = ChatReaderFaces.side

    var body: some View {
        if expand.isExpanded {
            ChatSeenList(seen: seen, authors: authors, avatars: avatars, owner: owner, onOpen: onOpen) { expand() }
                .transition(.opacity)
        } else {
            line
        }
    }

    private var line: some View {
        Button {
            expand()
        } label: {
            HStack(spacing: SharedStyle.Space.x12) {
                Text(seen.views)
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
        .accessibilityLabel(seen.title)
    }

    private var picture: UIImage {
        let faces = seen.faces.compactMap { ChatReaderFace.of($0, authors: authors, avatars: avatars, owner: owner) }
        return ChatReaderFaces.image(faces, side: faceSide, scale: displayScale, colorScheme: colorScheme)
    }
}

// MARK: - The long press

/// A long press on a bubble lifts it where it stands over the dimmed window, its own menu by it (style guide 4в8),
/// drawn over the whole window from the list's cell; on the mac a right click opens the same menu at the pointer and
/// lifts nothing, the bubble staying as it is (owner, 2026-12-14). The lines and the lifted copy are built only when it
/// opens; the bubble itself is hidden while its copy is up, which moves when the menu does not fit by it.
struct ChatBubbleHold<Lifted: View>: ViewModifier {
    let isEnabled: Bool
    /// ours opens from the trailing edge
    let trailing: Bool
    let entries: () -> [KitMenuEntry]
    @ViewBuilder let lifted: () -> Lifted

    @State private var place = KitWindowFrame()
    @State private var cover = KitMenuCover()
    @State private var press: CGFloat = 1

    func body(content: Content) -> some View {
        content
            .kitHoldPress(press)
            .background(KitHoldAnchor(
                frame: place, isEnabled: isEnabled, onHold: { open() }, onSecondaryClick: { open(at: $0) },
                onPress: { press = $0 ? KitHoldPress.scale(width: place.rect.width) : 1 }
            ))
            .onDisappear {
                cover.close()
                place.hidesDrawing(false)
            }
            .accessibilityAction(named: String(localized: "Chat.message.menu", defaultValue: "Actions")) {
                if isEnabled { open() }
            }
    }

    private func open(at pointer: CGPoint? = nil) {
        let lines = entries()
        guard !lines.isEmpty, !cover.isOpen else { return }
        var picked: (() -> Void)?
        let deferred = lines.map { $0.deferred { picked = $0 } }
        let cover = cover
        let place = place
        let menu = ChatBubbleHoldCover(
            place: place, trailing: trailing, pointer: pointer, entries: deferred, lifted: lifted(),
            // hidden only once its copy is drawn, so no frame lacks both; a right click's menu draws no copy, and
            // the bubble stays
            onShown: { if cover.isOpen { place.hidesDrawing(true) } },
            onLeave: { place.hidesDrawing(false) },
            onDismiss: {
                place.hidesDrawing(false)
                cover.close()
            }
        )
        KitScreenKeyboard.dismiss(in: place.window)
        cover.open(menu, environment: place.environment, in: place.window) {
            KitMenuButton<EmptyView>.run(picked)
        }
    }
}

/// the bubble where it stands, untouchable, and the own menu by it; gone by any way, it gives the bubble back. The
/// keyboard going as it opens, the list slides down, and the copy goes with it
private struct ChatBubbleHoldCover<Lifted: View>: View {
    let place: KitWindowFrame
    let trailing: Bool
    let pointer: CGPoint?
    let entries: [KitMenuEntry]
    let lifted: Lifted
    /// the copy is in the window
    let onShown: () -> Void
    /// a line acted: the bubble back at once, the copy fading over it
    let onLeave: () -> Void
    let onDismiss: () -> Void
    @State private var source: CGRect

    init(
        place: KitWindowFrame, trailing: Bool, pointer: CGPoint?, entries: [KitMenuEntry], lifted: Lifted,
        onShown: @escaping () -> Void, onLeave: @escaping () -> Void, onDismiss: @escaping () -> Void
    ) {
        self.place = place
        self.trailing = trailing
        self.pointer = pointer
        self.entries = entries
        self.lifted = lifted
        self.onShown = onShown
        self.onLeave = onLeave
        self.onDismiss = onDismiss
        _source = State(initialValue: place.rect)
    }

    var body: some View {
        KitLiftOverlay(source: source, trailing: trailing, pointer: pointer, entries: entries, onDismiss: onDismiss, onLeave: onLeave) {
            lifted
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .onAppear(perform: onShown)
        }
        .onAppear {
            // the list is laid out without the keyboard a turn later
            DispatchQueue.main.async {
                guard place.window != nil, place.rect != source else { return }
                withAnimation(SharedStyle.Motion.menu) { source = place.rect }
            }
        }
        .onDisappear(perform: onDismiss)
    }
}
