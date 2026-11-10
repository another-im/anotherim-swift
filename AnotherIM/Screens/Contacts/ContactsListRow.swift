import SwiftfulRouting
import SwiftUI

struct ContactsListRow: View {
    @Environment(\.router) private var router
    @Environment(\.chatPane) private var chatPane
    @EnvironmentObject private var env: AppEnvironment
    private let avatars: AvatarService
    /// The contact's picture alone is observed, not every one that arrives.
    @ObservedObject private var avatar: AvatarSlot

    let owner: BareJID
    let jid: BareJID
    let displayName: String
    let item: RosterContactSnapshot?
    let presence: PresenceContactSnapshot?
    let hasIncomingRequest: Bool
    let isBlocked: Bool
    let blockingSupported: Bool
    let onRequest: () -> Void
    let onUnsubscribe: () -> Void
    let onApprove: () -> Void
    let onReject: () -> Void
    let onDelete: () -> Void
    let onBlock: () -> Void
    let onUnblock: () -> Void
    /// The roster groups' verbs; `nil` for someone not in the roster.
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
        _avatar = ObservedObject(wrappedValue: avatars.slot(for: jid, account: owner))
        self.owner = owner
        self.jid = jid
        self.displayName = displayName
        self.item = item
        self.presence = presence
        self.hasIncomingRequest = hasIncomingRequest
        self.isBlocked = isBlocked
        self.blockingSupported = blockingSupported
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
        SharedActionListRow(
            iconType: avatar.iconType,
            text: displayName,
            avatarLetterSource: displayName,
            isTextPlaceholder: item == nil,
            controlType: .none,
            iconOverlay: iconMark,
            subBlock: subBlock
        )
        .opacity(isBlocked ? 0.6 : 1)
        .onTapGesture {
            startChat()
        }
        .task {
            await avatars.request(jid, account: owner)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if item != nil {
                Button {
                    showDeleteAlert()
                } label: {
                    Label("", systemImage: "trash")
                }
                .tint(Color.red)
            }
        }
        .contextMenu {
            Section {
                subscriptionContextMenu
            } header: {
                Text(.contactsSubscriptionActionsTitle)
            }

            Divider()

            Button(String(localized: .contactsActionSendMessage), systemImage: "message", action: startChat)

            Divider()

            Button(String(localized: .contactsActionEditContact), systemImage: "person.text.rectangle", action: showContactInfo)

            Button(String(localized: "Contacts.Action.refreshAvatar", defaultValue: "Refresh avatar"), systemImage: "arrow.clockwise") {
                Task {
                    await avatars.refresh(jid, account: owner)
                }
            }

            if groupMenu != nil {
                Divider()

                groupContextMenu
            }

            if blockingSupported {
                Divider()

                if isBlocked {
                    Button(
                        String(localized: "Contacts.Action.unblock", defaultValue: "Unblock contact"),
                        systemImage: "hand.raised.slash",
                        action: onUnblock
                    )
                } else {
                    Button(
                        String(localized: "Contacts.Action.block"),
                        systemImage: "hand.raised.fill",
                        role: .destructive,
                        action: showBlockAlert
                    )
                }
            }

            if item != nil {
                Divider()

                Button(String(localized: .contactsActionDeleteContact), systemImage: "trash", role: .destructive) {
                    showDeleteAlert()
                }
            }
        }
    }
}

// MARK: - Components
private extension ContactsListRow {
    @ViewBuilder
    func iconMark() -> some View {
        if receivesPresence, !isBlocked {
            Circle()
                .fill(presenceColor)
                .frame(width: 10, height: 10)
                .overlay {
                    Circle()
                        .stroke(SharedStyle.Colors.Background.light, lineWidth: 2)
                }
        }
    }

    @ViewBuilder
    func subBlock() -> some View {
        if let subLine {
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(subLine)
                    if subscriptionText != nil {
                        Text(String(localized: .contactsSubscriptionLongPressHint))
                    }
                }
                .font(SharedStyle.Fonts.sub1)
                .foregroundColor(SharedStyle.Colors.Text.placeholder)
                Spacer()
            }
        } else {
            EmptyView()
        }
    }

    var subLine: String? {
        if isBlocked {
            return String(localized: "Contacts.Status.blocked", defaultValue: "Blocked")
        }
        if let subscriptionText {
            return subscriptionText
        }
        if let status = presence?.status, receivesPresence, presence?.isAvailable == true {
            return status
        }
        return nil
    }
}

// MARK: - helpers
private extension ContactsListRow {
    func showDeleteAlert() {
        router.showAlert(
            .alert,
            title: String(localized: .contactsActionDeleteContact),
            subtitle: String(localized: .contactsDeleteMessage)
        ) {
            Button(role: .cancel) {} label: {
                Text(String(localized: .globalCancel))
            }
            Button(role: .destructive) {
                onDelete()
            } label: {
                Text(String(localized: .globalOk))
            }
        }
    }

    func showBlockAlert() {
        router.showAlert(
            .alert,
            title: String(localized: "Contacts.Action.block"),
            subtitle: String(
                localized: "Contacts.Block.message",
                defaultValue: "\(displayName) will not be able to message or call you."
            )
        ) {
            Button(role: .cancel) {} label: {
                Text(String(localized: .globalCancel))
            }
            Button(role: .destructive) {
                onBlock()
            } label: {
                Text(String(localized: "Contacts.Action.block"))
            }
        }
    }

    func showContactInfo() {
        router.showScreen(.push) { _ in
            ContactInfoScreen(viewModel: .init(
                appEnv: env,
                owner: owner,
                peerJID: jid,
                initialItem: item
            ))
        }
    }

    func startChat() {
        router.showChat(in: chatPane, owner: owner, peer: jid, .init(
            appEnv: env,
            owner: owner,
            peer: jid,
            displayName: displayName
        ))
    }
}

// MARK: - Subscriptions stuff
extension ContactsListRow {
    var hasOutgoingRequest: Bool {
        item?.ask == .subscribe
    }

    private var receivesPresence: Bool {
        item?.subscription == .to || item?.subscription == .both
    }

    private var sharesPresence: Bool {
        item?.subscription == .from || item?.subscription == .both
    }

    var subscriptionText: String? {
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

    @ViewBuilder private var subscriptionContextMenu: some View {
        if hasIncomingRequest {
            Button(
                String(localized: .contactsSubscriptionApprove),
                systemImage: "checkmark",
                action: onApprove
            )
            Button(
                String(localized: .contactsSubscriptionReject),
                systemImage: "xmark",
                role: .destructive,
                action: onReject
            )
        }

        if hasOutgoingRequest {
            Button(
                String(localized: .contactsSubscriptionCancelRequest),
                systemImage: "xmark.circle",
                role: .destructive,
                action: onUnsubscribe
            )
        } else if receivesPresence {
            Button(
                String(localized: .contactsSubscriptionStopReceiving),
                systemImage: "eye.slash",
                role: .destructive,
                action: onUnsubscribe
            )
        } else {
            Button(
                String(localized: .contactsSubscriptionRequest),
                systemImage: "person.badge.plus",
                action: onRequest
            )
        }

        if sharesPresence {
            Button(
                String(localized: .contactsSubscriptionStopSharing),
                systemImage: "person.badge.minus",
                role: .destructive,
                action: onReject
            )
        } else if item?.approved == true, !hasIncomingRequest {
            Button(
                String(localized: .contactsSubscriptionRevokeApproval),
                systemImage: "hand.raised.slash",
                role: .destructive,
                action: onReject
            )
        }
    }

    var presenceColor: Color {
        guard let presence, presence.isAvailable else {
            return SharedStyle.Colors.Shape.lightBorder
        }

        switch presence.show {
        case .available:
            return SharedStyle.Colors.Status.greenLight

        case .chat:
            return SharedStyle.Colors.Status.green

        case .away:
            return SharedStyle.Colors.Status.yellow

        case .extendedAway:
            return SharedStyle.Colors.Status.orange

        case .doNotDisturb:
            return SharedStyle.Colors.Status.red
        }
    }
}
