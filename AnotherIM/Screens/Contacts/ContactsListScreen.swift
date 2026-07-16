import SwiftUI
import UIKit

struct ContactsListScreen: View {
    @Environment(\.router) private var router
    @EnvironmentObject private var env: AppEnvironment
    @ObservedObject private var viewModel: ContactsListViewModel

    init(viewModel: ContactsListViewModel) {
        self.viewModel = viewModel
    }

    var body: some View {
        SharedRevealScrollView(
            revealHeight: UIConstants.SearchBar.height,
            canKeepRevealPresented: {
                !viewModel.searchString.isEmpty
            },
            reveal: {
                SharedSearchBar(text: $viewModel.searchString)
            },
            content: {
                if !viewModel.hasLoaded {
                    ProgressView()
                        .containerRelativeFrame([.horizontal, .vertical])
                } else if
                    viewModel.contacts.values.flatMap({ $0 }).isEmpty,
                    viewModel.subscriptionRequests.values.allSatisfy(\.isEmpty)
                // swiftlint:disable:next opening_brace
                {
                    if viewModel.searchString.isEmpty {
                        emptyContactsView
                    } else {
                        emptySearchResultsView
                    }
                } else {
                    contactsView
                }
            }
        )
        .sharedTopBar(
            title: L10n.Contacts.title,
            subtitle: nil,
            trailing: {
                SharedTopBarButton(
                    image: Image(systemName: "plus"),
                    action: {
                        router.showScreen(.fullScreenCover) { _ in
                            AddContactScreen(viewModel: .init(appEnv: env))
                        }
                    }
                )
            }
        )
        .background(Color.Material.Background.light)
        .onChange(of: viewModel.changingPhase) { _, new in
            if case .changingError = new {
                router.showAlert(
                    .alert,
                    title: L10n.Global.error,
                    subtitle: L10n.Contacts.Add.Error.performing
                ) {
                    Button(L10n.Global.ok, role: .cancel) {
                        viewModel.resetPhase()
                    }
                }
            }
        }
    }

    private var contactsView: some View {
        LazyVStack(spacing: 0) {
            orphanSubscriptionRequestsView

            ForEach(viewModel.contacts.keys.sorted(), id: \.self) { owner in
                if viewModel.contacts.count > 1 {
                    SharedSectionTitle(text: owner.rawValue)
                }

                ForEach(viewModel.contacts[owner] ?? []) { item in
                    ContactsScreenRow(
                        owner: owner,
                        item: item,
                        avatar: viewModel.avatars[owner]?[item.jid],
                        presence: viewModel.presences[owner]?[item.jid],
                        hasIncomingRequest: viewModel.subscriptionRequests[owner]?.contains(item.jid) == true,
                        appEnv: env,
                        onRequest: {
                            Task {
                                await viewModel.requestSubscription(owner: owner, jid: item.jid)
                            }
                        },
                        onUnsubscribe: {
                            Task {
                                await viewModel.unsubscribe(owner: owner, jid: item.jid)
                            }
                        },
                        onApprove: {
                            Task {
                                await viewModel.approveSubscription(owner: owner, jid: item.jid)
                            }
                        },
                        onReject: {
                            Task {
                                await viewModel.rejectSubscription(owner: owner, jid: item.jid)
                            }
                        },
                        onDelete: {
                            Task {
                                await viewModel.removeContact(owner: owner, item: item)
                            }
                        }
                    )
                }
            }
        }
        .background(Color.Material.Background.light)
        .skeleton { viewModel.changingPhase != .idle }
    }

    private var orphanSubscriptionRequestsView: some View {
        ForEach(viewModel.subscriptionRequests.keys.sorted(), id: \.self) { owner in
            let requests = viewModel.subscriptionRequests[owner] ?? []
            let orphanRequests = requests.filter {
                !viewModel.containsContact($0, owner: owner)
            }
            if !orphanRequests.isEmpty {
                SharedSectionTitle(
                    text: L10n.Contacts.Subscription.requestsTitle(owner.rawValue)
                )
                ForEach(orphanRequests.sorted()) { jid in
                    SubscriptionRequestRow(
                        jid: jid,
                        onReject: {
                            Task {
                                await viewModel.rejectSubscription(owner: owner, jid: jid)
                            }
                        },
                        onApprove: {
                            Task {
                                await viewModel.approveSubscription(owner: owner, jid: jid)
                            }
                        }
                    )
                }
            }
        }
    }

    private var emptyContactsView: some View {
        ContentUnavailableView {
            Label(L10n.Contacts.Empty.title, systemImage: "person.crop.circle.badge.questionmark")
        } description: {
            Text(L10n.Contacts.Empty.subtitle)
        }
        .containerRelativeFrame([.horizontal, .vertical])
    }

    private var emptySearchResultsView: some View {
        ContentUnavailableView {
            Label(L10n.Contacts.Search.emptyTitle, systemImage: "magnifyingglass")
        } description: {
            Text(L10n.Contacts.Search.emptySubtitle)
        }
        .containerRelativeFrame([.horizontal, .vertical])
    }
}

private struct SubscriptionRequestRow: View {
    let jid: BareJID
    let onReject: () -> Void
    let onApprove: () -> Void

    var body: some View {
        HStack(spacing: UIConstants.Spacing.default) {
            SharedAvatarView(
                iconType: .charCircle(jid.rawValue.firstLetter),
                iconSize: .medium
            )

            VStack(alignment: .leading, spacing: 2) {
                Text(jid.rawValue)
                    .font(.body2)
                    .foregroundStyle(Color.Material.Text.main)
                    .lineLimit(1)

                Text(L10n.Contacts.Subscription.incoming)
                    .font(.body3)
                    .foregroundStyle(Color.Material.Text.sub)
                    .lineLimit(1)
            }

            Spacer()

            Button(L10n.Contacts.Subscription.reject, role: .destructive, action: onReject)
            Button(L10n.Contacts.Subscription.approve, action: onApprove)
        }
        .padding(.horizontal, UIConstants.Padding.default)
        .padding(.vertical, UIConstants.Padding.small)
        .background(Color.Material.Background.light)
    }
}

private struct ContactsScreenRow: View {
    @Environment(\.router) private var router

    let owner: BareJID
    let item: RosterContactSnapshot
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
        item.name ?? item.jid.rawValue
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
        item.subscription == .to || item.subscription == .both
    }

    private var sharesPresence: Bool {
        item.subscription == .from || item.subscription == .both
    }

    private var subscriptionText: String {
        if hasIncomingRequest, item.ask == .subscribe {
            return L10n.Contacts.Subscription.mutualPending
        }
        if hasIncomingRequest {
            return L10n.Contacts.Subscription.incoming
        }
        if item.ask == .subscribe {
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
        if item.approved {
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
                    Circle()
                        .fill(presence?.isAvailable == true ? Color.green : Color.gray)
                        .frame(width: 10, height: 10)
                        .overlay {
                            Circle().stroke(Color.Material.Background.light, lineWidth: 2)
                        }
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(name)
                        .foregroundStyle(Color.Material.Text.main)
                        .font(.body2)
                        .lineLimit(1)

                    Text(presenceText)
                        .foregroundStyle(Color.Material.Text.sub)
                        .font(.body3)
                        .lineLimit(1)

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
            Button {
                showDeleteAlert()
            } label: {
                Label("", systemImage: "trash")
            }
            .tint(Color.red)
        }
        .contextMenu {
            subscriptionContextMenu

            Button(L10n.Contacts.Action.sendMessage, systemImage: "message", action: startChat)

            Button(L10n.Contacts.Action.deleteContact, systemImage: "trash", role: .destructive) {
                showDeleteAlert()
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

        if item.ask == .subscribe {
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

        if item.approved, !sharesPresence, !hasIncomingRequest {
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

        if item.ask == .subscribe {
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
        } else if item.approved, !hasIncomingRequest {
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
            peerJID: item.jid,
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
