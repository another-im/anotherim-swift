import SwiftUI
import UIKit

struct ContactsListScreen: View {
    @Environment(\.router) private var router
    @EnvironmentObject private var env: AppEnvironment
    @StateObject private var viewModel: ContactsListViewModel

    init(viewModel: ContactsListViewModel) {
        _viewModel = StateObject(wrappedValue: viewModel)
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
                if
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
        .task {
            await viewModel.start()
        }
        .onDisappear {
            viewModel.stop()
        }
    }

    private var contactsView: some View {
        LazyVStack(spacing: 0) {
            subscriptionRequestsView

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
                        appEnv: env
                    ) {
                        Task {
                            await viewModel.removeContact(owner: owner, item: item)
                        }
                    }
                }
            }
        }
        .background(Color.Material.Background.light)
        .skeleton { viewModel.changingPhase != .idle }
    }

    private var subscriptionRequestsView: some View {
        ForEach(viewModel.subscriptionRequests.keys.sorted(), id: \.self) { owner in
            let requests = viewModel.subscriptionRequests[owner] ?? []
            if !requests.isEmpty {
                SharedSectionTitle(text: "Subscription requests · \(owner.rawValue)")
                ForEach(requests.sorted()) { jid in
                    HStack(spacing: UIConstants.Spacing.default) {
                        SharedAvatarView(
                            iconType: .charCircle(jid.rawValue.firstLetter),
                            iconSize: .medium
                        )

                        Text(jid.rawValue)
                            .font(.body2)
                            .foregroundStyle(Color.Material.Text.main)

                        Spacer()

                        Button("Reject", role: .destructive) {
                            Task {
                                await viewModel.rejectSubscription(owner: owner, jid: jid)
                            }
                        }

                        Button("Approve") {
                            Task {
                                await viewModel.approveSubscription(owner: owner, jid: jid)
                            }
                        }
                    }
                    .padding(.horizontal, UIConstants.Padding.default)
                    .padding(.vertical, UIConstants.Padding.small)
                    .background(Color.Material.Background.light)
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

private struct ContactsScreenRow: View {
    @Environment(\.router) private var router

    let owner: BareJID
    let item: RosterContactSnapshot
    let avatar: AvatarSnapshot?
    let presence: PresenceContactSnapshot?
    let appEnv: AppEnvironment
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
        guard let presence, presence.isAvailable else { return "Offline" }
        if let status = presence.status, !status.isEmpty {
            return status
        }
        return "Online"
    }

    var body: some View {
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
            }

            Spacer()
        }
        .padding(.horizontal, UIConstants.Padding.default)
        .padding(.vertical, UIConstants.Padding.small)
        .background(Color.Material.Background.light)
        .contentShape(Rectangle())
        .onTapGesture(perform: startChat)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button {
                showDeleteAlert()
            } label: {
                Label("", systemImage: "trash")
            }
            .tint(Color.red)
        }
        .contextMenu {
            Button(L10n.Contacts.Action.sendMessage, systemImage: "message", action: startChat)

            Button(L10n.Contacts.Action.deleteContact, systemImage: "trash", role: .destructive) {
                showDeleteAlert()
            }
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
