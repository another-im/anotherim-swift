import SwiftUI
import UIKit

struct ContactsListRow: View {
    @Environment(\.router) private var router

    let owner: BareJID
    let jid: BareJID
    let item: RosterContactSnapshot?
    let avatar: AvatarSnapshot?
    let presence: PresenceContactSnapshot?
    let hasIncomingRequest: Bool
    let appEnv: AppEnvironment
    let onRequest: () -> Void
    let onUnsubscribe: () -> Void
    let onApprove: () -> Void
    let onReject: () -> Void
    let onDelete: () -> Void

    private var name: String {
        item?.name ?? jid.rawValue
    }

    private var iconType: SharedListRowIconType {
        guard let avatar, let image = UIImage(data: avatar.data) else {
            return .charCircle(name.firstLetter)
        }
        return .image(Image(uiImage: image), .clear)
    }

    private var presenceText: String {
        guard let presence, presence.isAvailable else { return L10n.Contacts.Presence.offline }
        if let status = presence.status, !status.isEmpty {
            return status
        }
        return L10n.Contacts.Presence.online
    }

    private var receivesPresence: Bool {
        item?.subscription == .to || item?.subscription == .both
    }

    private var sharesPresence: Bool {
        item?.subscription == .from || item?.subscription == .both
    }

    private var hasOutgoingRequest: Bool {
        item?.ask == .subscribe
    }

    private var subscriptionText: String {
        if hasIncomingRequest, hasOutgoingRequest {
            return L10n.Contacts.Subscription.mutualPending
        }
        if hasIncomingRequest {
            return L10n.Contacts.Subscription.incoming
        }
        if hasOutgoingRequest {
            return L10n.Contacts.Subscription.waiting
        }
        if receivesPresence, sharesPresence {
            return L10n.Contacts.Subscription.mutual
        }
        if receivesPresence {
            return L10n.Contacts.Subscription.receiving
        }
        if sharesPresence {
            return L10n.Contacts.Subscription.sharing
        }
        if item?.approved == true {
            return L10n.Contacts.Subscription.preapproved
        }
        return L10n.Contacts.Subscription.none
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: UIConstants.Spacing.default) {
                SharedAvatarView(
                    iconType: iconType,
                    iconSize: .medium
                )
                .overlay(alignment: .bottomTrailing) {
                    if item != nil {
                        Circle()
                            .fill(presence?.isAvailable == true ? Color.green : Color.gray)
                            .frame(width: 10, height: 10)
                            .overlay {
                                Circle().stroke(Color.Material.Background.light, lineWidth: 2)
                            }
                    }
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(name)
                        .foregroundStyle(Color.Material.Text.main)
                        .font(.body2)
                        .lineLimit(1)

                    if item != nil {
                        Text(presenceText)
                            .foregroundStyle(Color.Material.Text.sub)
                            .font(.body3)
                            .lineLimit(1)
                    }

                    Text(subscriptionText)
                        .foregroundStyle(Color.Material.Text.sub)
                        .font(.body3)
                        .lineLimit(1)
                }

                Spacer()
            }
            .contentShape(Rectangle())
            .onTapGesture(perform: startChat)

            subscriptionControls
        }
        .padding(.horizontal, UIConstants.Padding.default)
        .padding(.vertical, UIConstants.Padding.small)
        .background(Color.Material.Background.light)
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
            subscriptionContextMenu

            Button(L10n.Contacts.Action.sendMessage, systemImage: "message", action: startChat)

            if item != nil {
                Button(L10n.Contacts.Action.deleteContact, systemImage: "trash", role: .destructive) {
                    showDeleteAlert()
                }
            }
        }
    }

    @ViewBuilder
    private var subscriptionControls: some View {
        if hasIncomingRequest {
            HStack {
                Text(L10n.Contacts.Subscription.incomingPrompt)
                    .font(.body3)
                    .foregroundStyle(Color.Material.Text.sub)

                Spacer()

                Button(L10n.Contacts.Subscription.reject, role: .destructive, action: onReject)
                Button(L10n.Contacts.Subscription.approve, action: onApprove)
            }
            .padding(.top, UIConstants.Padding.small)
        }

        if hasOutgoingRequest {
            HStack {
                Text(L10n.Contacts.Subscription.waiting)
                    .font(.body3)
                    .foregroundStyle(Color.Material.Text.sub)

                Spacer()

                Button(L10n.Contacts.Subscription.cancelRequest, action: onUnsubscribe)
                    .buttonStyle(.bordered)
            }
            .padding(.top, UIConstants.Padding.small)
        } else if !receivesPresence {
            HStack {
                Text(L10n.Contacts.Subscription.requestPrompt)
                    .font(.body3)
                    .foregroundStyle(Color.Material.Text.sub)

                Spacer()

                Button(L10n.Contacts.Subscription.request, action: onRequest)
                    .buttonStyle(.borderedProminent)
            }
            .padding(.top, UIConstants.Padding.small)
        }

        if item?.approved == true, !sharesPresence, !hasIncomingRequest {
            HStack {
                Text(L10n.Contacts.Subscription.preapproved)
                    .font(.body3)
                    .foregroundStyle(Color.Material.Text.sub)

                Spacer()

                Button(L10n.Contacts.Subscription.revokeApproval, action: onReject)
                    .buttonStyle(.bordered)
            }
            .padding(.top, UIConstants.Padding.small)
        }
    }

    @ViewBuilder
    private var subscriptionContextMenu: some View {
        if hasIncomingRequest {
            Button(L10n.Contacts.Subscription.approve, systemImage: "checkmark", action: onApprove)
            Button(
                L10n.Contacts.Subscription.reject,
                systemImage: "xmark",
                role: .destructive,
                action: onReject
            )
        }

        if hasOutgoingRequest {
            Button(
                L10n.Contacts.Subscription.cancelRequest,
                systemImage: "xmark.circle",
                role: .destructive,
                action: onUnsubscribe
            )
        } else if receivesPresence {
            Button(
                L10n.Contacts.Subscription.stopReceiving,
                systemImage: "eye.slash",
                role: .destructive,
                action: onUnsubscribe
            )
        } else {
            Button(
                L10n.Contacts.Subscription.request,
                systemImage: "person.badge.plus",
                action: onRequest
            )
        }

        if sharesPresence {
            Button(
                L10n.Contacts.Subscription.stopSharing,
                systemImage: "person.badge.minus",
                role: .destructive,
                action: onReject
            )
        } else if item?.approved == true, !hasIncomingRequest {
            Button(
                L10n.Contacts.Subscription.revokeApproval,
                systemImage: "hand.raised.slash",
                role: .destructive,
                action: onReject
            )
        }
    }

    private func startChat() {
        let chat = ChatSummarySnapshot(
            peerJID: jid,
            lastLocalID: "",
            preview: nil,
            previewTruncated: false,
            timestamp: 0,
            archiveSequence: 0,
            direction: .inbound,
            delivery: .received,
            encryption: .none,
            unreadCount: 0
        )
        router.showScreen(.push) { _ in
            // ChatScreen(viewModel: .init(
            //     appEnv: appEnv,
            //     owner: owner,
            //     chat: chat
            // ))
        }
    }

    private func showDeleteAlert() {
        router.showAlert(
            .alert,
            title: L10n.Contacts.Action.deleteContact,
            subtitle: L10n.Contacts.Delete.message
        ) {
            Button(role: .cancel) {} label: {
                Text(L10n.Global.cancel)
            }
            Button(role: .destructive) {
                onDelete()
            } label: {
                Text(L10n.Global.ok)
            }
        }
    }
}
