import SwiftfulRouting
import SwiftUI

/// A contact's row: the picture with the presence dot while we see their presence, the name (grey for a request from
/// someone not in the roster), under it Blocked, the request's state or their status; the rule from the words to the
/// edge. A tap opens the chat; swiped from the trailing edge, Delete; held, the own menu with the subscription,
/// the chat, the card, the picture, the groups, Block and Delete.
struct ContactsListRow: View {
    @Environment(\.router) private var router
    @Environment(\.chatPane) private var chatPane
    @EnvironmentObject private var env: AppEnvironment
    private let avatars: AvatarService

    let owner: BareJID
    let jid: BareJID
    let displayName: String
    let item: RosterContactSnapshot?
    let presence: PresenceContactSnapshot?
    let hasIncomingRequest: Bool
    let isBlocked: Bool
    let blockingSupported: Bool
    let swipeEdge: KitSwipe.Edge?
    let onSwipeOpenChange: (KitSwipe.Edge?) -> Void
    let onRequest: () -> Void
    let onUnsubscribe: () -> Void
    let onApprove: () -> Void
    let onReject: () -> Void
    let onDelete: () -> Void
    let onBlock: () -> Void
    let onUnblock: () -> Void
    /// the roster groups' verbs; nil for someone not in the roster
    let groupMenu: ContactGroupMenu?

    init(
        avatars: AvatarService,
        owner: BareJID,
        jid: BareJID,
        displayName: String,
        item: RosterContactSnapshot?,
        presence: PresenceContactSnapshot?,
        hasIncomingRequest: Bool,
        isBlocked: Bool,
        blockingSupported: Bool,
        swipeEdge: KitSwipe.Edge? = nil,
        onSwipeOpenChange: @escaping (KitSwipe.Edge?) -> Void = { _ in },
        onRequest: @escaping () -> Void,
        onUnsubscribe: @escaping () -> Void,
        onApprove: @escaping () -> Void,
        onReject: @escaping () -> Void,
        onDelete: @escaping () -> Void,
        onBlock: @escaping () -> Void,
        onUnblock: @escaping () -> Void,
        groupMenu: ContactGroupMenu? = nil
    ) {
        self.avatars = avatars
        self.owner = owner
        self.jid = jid
        self.displayName = displayName
        self.item = item
        self.presence = presence
        self.hasIncomingRequest = hasIncomingRequest
        self.isBlocked = isBlocked
        self.blockingSupported = blockingSupported
        self.swipeEdge = swipeEdge
        self.onSwipeOpenChange = onSwipeOpenChange
        self.onRequest = onRequest
        self.onUnsubscribe = onUnsubscribe
        self.onApprove = onApprove
        self.onReject = onReject
        self.onDelete = onDelete
        self.onBlock = onBlock
        self.onUnblock = onUnblock
        self.groupMenu = groupMenu
    }

    var body: some View {
        KitSwipeRow(
            leading: [],
            trailing: item == nil ? [] : [
                KitSwipeAction(id: "delete", title: String(localized: .contactsActionDeleteContact), systemImage: "trash", tint: SharedStyle.Colors.Status.red) {
                    onSwipeOpenChange(nil)
                    showDeleteAlert()
                }
            ],
            openEdge: swipeEdge,
            onOpenChange: onSwipeOpenChange
        ) {
            Button {
                if swipeEdge != nil {
                    withAnimation(KitSwipe.settle) { onSwipeOpenChange(nil) }
                } else {
                    startChat()
                }
            } label: {
                content
            }
            .buttonStyle(KitRowButtonStyle())
            .background(SharedStyle.Colors.Background.light)
            .kitHoldMenu { menu }
        }
    }

    private var content: some View {
        let avatarSide = SharedStyle.Fonts.element(SharedListRowIconSize.small.size)
        return HStack(spacing: SharedStyle.Space.x12) {
            KitAvatar(
                avatars: avatars,
                jid: jid,
                account: owner,
                size: .small,
                name: displayName,
                presence: receivesPresence && !isBlocked && presence?.isAvailable == true ? presence?.show.wire : nil,
                ring: SharedStyle.Colors.Background.light
            )
            VStack(alignment: .leading, spacing: SharedStyle.Space.x2) {
                Text(displayName)
                    .font(SharedStyle.Fonts.rowTitle)
                    .foregroundStyle(item == nil ? SharedStyle.Colors.Text.sub : SharedStyle.Colors.Text.main)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let subLine {
                    Text(subLine)
                        .font(SharedStyle.Fonts.rowPreview)
                        .foregroundStyle(isBlocked ? SharedStyle.Colors.Status.red : SharedStyle.Colors.Text.sub)
                        .lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, SharedStyle.Space.x16)
        .padding(.vertical, SharedStyle.Space.x8)
        .frame(minHeight: SharedStyle.Size.hitTarget)
        .overlay(alignment: .bottom) {
            KitRowSeparator(leadingInset: SharedStyle.Space.x16 + avatarSide + SharedStyle.Space.x12)
        }
        .opacity(isBlocked ? 0.6 : 1)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var menu: [KitMenuEntry] {
        var entries: [KitMenuEntry] = [.note("subscription", String(localized: .contactsSubscriptionActionsTitle))]
        entries += subscriptionMenu
        entries.append(.separator("chat"))
        entries.append(.item(KitMenuItem(id: "chat", title: String(localized: .contactsActionSendMessage), systemImage: "message", action: startChat)))
        entries.append(.separator("card"))
        entries.append(.item(KitMenuItem(id: "card", title: String(localized: .contactsActionEditContact), systemImage: "person.text.rectangle", action: showContactInfo)))
        entries.append(.item(KitMenuItem(id: "avatar", title: String(localized: "Contacts.Action.refreshAvatar", defaultValue: "Refresh avatar"), systemImage: "arrow.clockwise") {
            Task { await avatars.refresh(jid, account: owner) }
        }))
        if let groupMenu {
            entries.append(.separator("groups"))
            entries += groupMenu.entries
        }
        if blockingSupported {
            entries.append(.separator("block"))
            if isBlocked {
                entries.append(.item(KitMenuItem(id: "unblock", title: String(localized: "Contacts.Action.unblock", defaultValue: "Unblock contact"), systemImage: "hand.raised.slash", action: onUnblock)))
            } else {
                entries.append(.item(KitMenuItem(id: "block", title: String(localized: "Contacts.Action.block"), systemImage: "hand.raised", role: .destructive, action: showBlockAlert)))
            }
        }
        if item != nil {
            entries.append(.separator("delete"))
            entries.append(.item(KitMenuItem(id: "delete", title: String(localized: .contactsActionDeleteContact), systemImage: "trash", role: .destructive, action: showDeleteAlert)))
        }
        return entries
    }

    private var subscriptionMenu: [KitMenuEntry] {
        var entries: [KitMenuEntry] = []
        func add(_ id: String, _ title: String, _ image: String, destructive: Bool = false, _ action: @escaping () -> Void) {
            entries.append(.item(KitMenuItem(id: id, title: title, systemImage: image, role: destructive ? .destructive : .normal, action: action)))
        }
        if hasIncomingRequest {
            add("approve", String(localized: .contactsSubscriptionApprove), "checkmark", onApprove)
            add("reject", String(localized: .contactsSubscriptionReject), "xmark", destructive: true, onReject)
        }
        if hasOutgoingRequest {
            add("cancel", String(localized: .contactsSubscriptionCancelRequest), "xmark.circle", destructive: true, onUnsubscribe)
        } else if receivesPresence {
            add("stopReceiving", String(localized: .contactsSubscriptionStopReceiving), "eye.slash", destructive: true, onUnsubscribe)
        } else {
            add("request", String(localized: .contactsSubscriptionRequest), "person.badge.plus", onRequest)
        }
        if sharesPresence {
            add("stopSharing", String(localized: .contactsSubscriptionStopSharing), "person.badge.minus", destructive: true, onReject)
        } else if item?.approved == true, !hasIncomingRequest {
            add("revoke", String(localized: .contactsSubscriptionRevokeApproval), "hand.raised.slash", destructive: true, onReject)
        }
        return entries
    }

    /// Blocked, the request's state (and that the menu answers it), or their status while they are there
    private var subLine: String? {
        if isBlocked {
            return String(localized: "Contacts.Status.blocked", defaultValue: "Blocked")
        }
        if let subscriptionText {
            return "\(subscriptionText)\n\(String(localized: .contactsSubscriptionLongPressHint))"
        }
        if let status = presence?.status, !status.isEmpty, receivesPresence, presence?.isAvailable == true {
            return status
        }
        return nil
    }

    private var hasOutgoingRequest: Bool {
        item?.ask == .subscribe
    }

    private var receivesPresence: Bool {
        item?.subscription == .to || item?.subscription == .both
    }

    private var sharesPresence: Bool {
        item?.subscription == .from || item?.subscription == .both
    }

    private var subscriptionText: String? {
        if hasIncomingRequest, hasOutgoingRequest {
            return String(localized: .contactsSubscriptionMutualPending)
        }
        if hasOutgoingRequest {
            return String(localized: .contactsSubscriptionWaiting)
        }
        if hasIncomingRequest {
            return String(localized: .contactsSubscriptionIncoming)
        }
        return nil
    }

    private func showDeleteAlert() {
        router.showAlert(.alert, title: String(localized: .contactsActionDeleteContact), subtitle: nil) {
            Button(String(localized: .globalCancel), role: .cancel) {}
            Button(String(localized: .globalOk), role: .destructive, action: onDelete)
        }
    }

    private func showBlockAlert() {
        router.showAlert(
            .alert,
            title: String(localized: "Contacts.Action.block"),
            subtitle: String(localized: "Contacts.Block.message", defaultValue: "\(displayName) will not be able to message or call you")
        ) {
            Button(String(localized: .globalCancel), role: .cancel) {}
            Button(String(localized: "Contacts.Action.block"), role: .destructive, action: onBlock)
        }
    }

    private func showContactInfo() {
        router.showModal {
            ContactInfoScreen(viewModel: .init(appEnv: env, owner: owner, peerJID: jid, initialItem: item))
        }
    }

    private func startChat() {
        router.showChat(in: chatPane, owner: owner, peer: jid, .init(appEnv: env, owner: owner, peer: jid, displayName: displayName))
    }
}

/// What a contact row's menu needs to put the contact in a group.
struct ContactGroupMenu {
    /// what a New group… is for: beside their groups, or in place of them
    enum NewGroupMode: Equatable {
        case add
        case move
    }

    /// every group of the account
    let groups: [String]
    /// the contact's groups
    let current: [String]
    /// the group of the section the row is drawn in; nil under No group
    let section: String?
    let onChange: (ContactGroups.Change) -> Void
    let onNewGroup: (NewGroupMode) -> Void

    /// Add to group…, Move to group… and Remove from group, for a row's menu
    var entries: [KitMenuEntry] {
        let current = ContactGroups.normalized(current)
        let newGroup = String(localized: "Contacts.groups.new", defaultValue: "New group…")
        var entries: [KitMenuEntry] = [
            .item(KitMenuItem(
                id: "group.add",
                title: String(localized: "Contacts.groups.addTo", defaultValue: "Add to group…"),
                systemImage: "folder.badge.plus",
                children: groups.filter { !current.contains($0) }.map { group in
                    .item(KitMenuItem(id: "group.add." + group, title: group) { onChange(.add(group)) })
                } + [
                    .separator("group.add"),
                    .item(KitMenuItem(id: "group.add.new", title: newGroup, systemImage: "plus") { onNewGroup(.add) })
                ]
            ))
        ]
        if !current.isEmpty {
            entries.append(.item(KitMenuItem(
                id: "group.move",
                title: String(localized: "Contacts.groups.moveTo", defaultValue: "Move to group…"),
                systemImage: "folder",
                children: groups.filter { [$0] != current }.map { group in
                    .item(KitMenuItem(id: "group.move." + group, title: group) { onChange(.move(group)) })
                } + [
                    .separator("group.move"),
                    .item(KitMenuItem(id: "group.move.new", title: newGroup, systemImage: "plus") { onNewGroup(.move) })
                ]
            )))
        }
        if let section {
            entries.append(.item(KitMenuItem(id: "group.remove", title: String(localized: "Contacts.groups.removeFrom", defaultValue: "Remove from group"), systemImage: "folder.badge.minus") {
                onChange(.remove(section))
            }))
        }
        return entries
    }
}

/// A group's heading: the chevron and the name fold its rows away, the count says how many, a named group's menu
/// renames or deletes it. No group has no menu; while searching every section is open.
struct ContactGroupHeader: View {
    let title: String
    let count: Int
    let folded: Bool
    let canFold: Bool
    let isGroup: Bool
    let onToggle: () -> Void
    let onRename: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: SharedStyle.Space.x4) {
            Button(action: onToggle) {
                HStack(spacing: SharedStyle.Space.x6) {
                    Image(systemName: "chevron.down")
                        .font(SharedStyle.Fonts.caption.weight(.semibold))
                        .rotationEffect(.degrees(folded ? -90 : 0))
                        .opacity(canFold ? 1 : SharedStyle.Dim.muted)
                        .accessibilityHidden(true)
                    Text(title)
                        .font(SharedStyle.Fonts.sectionTitle)
                        .textCase(.uppercase)
                        .lineLimit(1)
                    Text(verbatim: "\(count)")
                        .font(SharedStyle.Fonts.caption2)
                        .padding(SharedStyle.Label.badge)
                        .background(Capsule().fill(Color(.tertiarySystemFill)))
                }
                .foregroundStyle(SharedStyle.Colors.Text.sub)
                .frame(minHeight: SharedStyle.Size.hitTarget)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!canFold)
            .accessibilityValue(folded
                ? String(localized: "Contacts.groups.folded", defaultValue: "Folded")
                : String(localized: "Contacts.groups.unfolded", defaultValue: "Open"))
            Spacer()
            if isGroup {
                KitMenuButton(entries: {
                    [
                        .item(KitMenuItem(id: "rename", title: String(localized: "Contacts.groups.rename", defaultValue: "Rename group…"), systemImage: "pencil", action: onRename)),
                        .item(KitMenuItem(id: "delete", title: String(localized: "Contacts.groups.delete", defaultValue: "Delete group…"), systemImage: "trash", role: .destructive, action: onDelete))
                    ]
                }, label: {
                    KitBarGlyph(systemImage: "ellipsis", tint: SharedStyle.Colors.Text.sub)
                })
                .accessibilityLabel(String(localized: "Contacts.groups.more", defaultValue: "Group actions"))
            }
        }
        .padding(.leading, SharedStyle.Space.x16)
        .padding(.trailing, SharedStyle.Space.x4)
        .padding(.top, SharedStyle.Space.x8)
        .frame(maxWidth: .infinity)
        .background(SharedStyle.Colors.Background.light)
    }
}

/// A name asked for in an alert: New group… or Rename group….
enum ContactGroupPrompt: Identifiable, Equatable {
    case newGroup(owner: BareJID, jid: BareJID, mode: ContactGroupMenu.NewGroupMode)
    case rename(owner: BareJID, group: String)

    var id: String {
        switch self {
        case .newGroup(let owner, let jid, let mode): "new \(owner.rawValue) \(jid.rawValue) \(mode)"
        case .rename(let owner, let group): "rename \(owner.rawValue) \(group)"
        }
    }

    var title: String {
        switch self {
        case .newGroup: String(localized: "Contacts.groups.newTitle", defaultValue: "New group")
        case .rename: String(localized: "Contacts.groups.renameTitle", defaultValue: "Rename group")
        }
    }

    var confirm: String {
        switch self {
        case .newGroup: String(localized: "Contacts.groups.create", defaultValue: "Create")
        case .rename: String(localized: "Contacts.groups.save", defaultValue: "Save")
        }
    }
}
