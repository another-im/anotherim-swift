import SwiftUI

struct ContactsListRow: View {
    @Environment(\.router) private var router
    @EnvironmentObject private var env: AppEnvironment

    let owner: BareJID
    let jid: BareJID
    let displayName: String
    let item: RosterContactSnapshot?
    let presence: PresenceContactSnapshot?
    let hasIncomingRequest: Bool
    let onRequest: () -> Void
    let onUnsubscribe: () -> Void
    let onApprove: () -> Void
    let onReject: () -> Void
    let onDelete: () -> Void
    let onBlock: () -> Void

    var body: some View {
        SharedActionListRow(
            iconType: iconType,
            text: displayName,
            avatarLetterSource: displayName,
            isTextPlaceholder: item == nil,
            controlType: .none,
            iconOverlay: iconMark,
            subBlock: subBlock
        )
        .onTapGesture {
            startChat()
        }
        .task {
            await env.avatars.request(jid, account: owner)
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
        .contextMenu(
            menuItems: {
                Section {
                    subscriptionContextMenu
                } header: {
                    Text(.contactsSubscriptionActionsTitle)
                }

                Divider()

                Button(String(localized: .contactsActionSendMessage), systemImage: "message", action: startChat)

                Divider()

                Button(String(localized: .contactsActionEditContact), action: showContactInfo)

                Button(String(localized: .contactsActionSelectContact)) {
                    print("\nSelect contactnot implemented\n")
                }

                Divider()

                Button(
                    String(localized: "Contacts.Action.block"),
                    systemImage: "hand.raised.fill",
                    role: .destructive,
                    action: onBlock
                )

                Divider()

                if item != nil {
                    Button(String(localized: .contactsActionDeleteContact), systemImage: "trash", role: .destructive) {
                        showDeleteAlert()
                    }
                }
            }
            // preview: {
            //     ConversationPreviewScreen()
            //         .frame(width: 400, height: 400)
            //         .task {
            //             await appStore.send(.conversationsList(.makeAndOpenConversation(with: item.jid)))
            //         }
            // }
        )
    }
}

// MARK: - Components
private extension ContactsListRow {
    @ViewBuilder
    func iconMark() -> some View {
        if receivesPresence {
            Circle()
                .fill(presenceColor)
                .frame(width: 10, height: 10)
                .overlay {
                    Circle()
                        .stroke(SharedStyle.Colors.Background.light, lineWidth: 2)
                }
        }
    }

    @ViewBuilder func subBlock() -> some View {
        if let subscriptionText {
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(subscriptionText)
                    Text(String(localized: .contactsSubscriptionLongPressHint))
                }
                .font(SharedStyle.Fonts.sub1)
                .foregroundColor(SharedStyle.Colors.Text.placeholder)
                Spacer()
            }
        } else {
            EmptyView()
        }
    }
}

// MARK: - helpers
private extension ContactsListRow {
    var iconType: SharedListRowIconType {
        env.avatars.iconType(for: jid, account: owner)
    }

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
        router.showScreen(.push) { _ in
            ChatScreen(viewModel: .init(
                appEnv: env,
                owner: owner,
                chat: .empty(peerJID: jid),
                displayName: displayName
            ))
        }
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

// struct ContactsListRow: View {
//     @Environment(\.router) private var router
//
//     let owner: BareJID
//     let jid: BareJID
//     let item: RosterContactSnapshot?
//     let avatar: AvatarSnapshot?
//     let presence: PresenceContactSnapshot?
//     let hasIncomingRequest: Bool
//     let appEnv: AppEnvironment
//     let onRequest: () -> Void
//     let onUnsubscribe: () -> Void
//     let onApprove: () -> Void
//     let onReject: () -> Void
//     let onDelete: () -> Void
//
//     var body: some View {
//         VStack(spacing: 0) {
//             HStack(spacing: SharedStyle.Spacing.default) {
//                 SharedAvatarView(
//                     iconType: iconType,
//                     iconSize: .medium
//                 )
//
//                 VStack(alignment: .leading, spacing: 2) {
//                     Text(name)
//                         .foregroundStyle(SharedStyle.Colors.Text.main)
//                         .font(.body2)
//                         .lineLimit(1)
//
//                     // if item != nil {
//                     //     Text(presenceText)
//                     //         .foregroundStyle(SharedStyle.Colors.Text.sub)
//                     //         .font(.body3)
//                     //         .lineLimit(1)
//                     // }
//                     //
//                     // Text(subscriptionText)
//                     //     .foregroundStyle(SharedStyle.Colors.Text.sub)
//                     //     .font(.body3)
//                     //     .lineLimit(1)
//                 }
//
//                 Spacer()
//             }
//             .contentShape(Rectangle())
//             .onTapGesture(perform: startChat)
//
//             // subscriptionControls
//         }
//         .padding(.horizontal, SharedStyle.Padding.default)
//         .padding(.vertical, SharedStyle.Padding.small)
//         .background(SharedStyle.Colors.Background.light)
//         .swipeActions(edge: .trailing, allowsFullSwipe: false) {
//             if item != nil {
//                 Button {
//                     showDeleteAlert()
//                 } label: {
//                     Label("", systemImage: "trash")
//                 }
//                 .tint(Color.red)
//             }
//         }
//         .contextMenu {
//             subscriptionContextMenu
//
//         }
//     }
//
//     @ViewBuilder
//     private var subscriptionControls: some View {
//         if hasIncomingRequest {
//             HStack {
//                 Text(String(localized:).Contacts.Subscription.incomingPrompt)
//                     .font(.body3)
//                     .foregroundStyle(SharedStyle.Colors.Text.sub)
//
//                 Spacer()
//
//                 Button(String(localized:).Contacts.Subscription.reject, role: .destructive, action: onReject)
//                 Button(String(localized:).Contacts.Subscription.approve, action: onApprove)
//             }
//             .padding(.top, SharedStyle.Padding.small)
//         }
//
//         if hasOutgoingRequest {
//             HStack {
//                 Text(String(localized:).Contacts.Subscription.waiting)
//                     .font(.body3)
//                     .foregroundStyle(SharedStyle.Colors.Text.sub)
//
//                 Spacer()
//
//                 Button(String(localized:).Contacts.Subscription.cancelRequest, action: onUnsubscribe)
//                     .buttonStyle(.bordered)
//             }
//             .padding(.top, SharedStyle.Padding.small)
//         } else if !receivesPresence {
//             HStack {
//                 Text(String(localized:).Contacts.Subscription.requestPrompt)
//                     .font(.body3)
//                     .foregroundStyle(SharedStyle.Colors.Text.sub)
//
//                 Spacer()
//
//                 Button(String(localized:).Contacts.Subscription.request, action: onRequest)
//                     .buttonStyle(.borderedProminent)
//             }
//             .padding(.top, SharedStyle.Padding.small)
//         }
//
//         if item?.approved == true, !sharesPresence, !hasIncomingRequest {
//             HStack {
//                 Text(String(localized:).Contacts.Subscription.preapproved)
//                     .font(.body3)
//                     .foregroundStyle(SharedStyle.Colors.Text.sub)
//
//                 Spacer()
//
//                 Button(String(localized:).Contacts.Subscription.revokeApproval, action: onReject)
//                     .buttonStyle(.bordered)
//             }
//             .padding(.top, SharedStyle.Padding.small)
//         }
//     }
//
// }
