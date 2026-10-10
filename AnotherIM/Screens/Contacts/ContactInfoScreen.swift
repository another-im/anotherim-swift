import SwiftfulRouting
import SwiftUI
import UIKit

/// The contact details page (porting guide D1): avatar, JID, roster name,
/// the sharing note, presence and resources, "Media, files and links",
/// their OMEMO devices, and the actions -- open chat, call, block or
/// unblock, remove.
struct ContactInfoScreen: View {
    @Environment(\.router) private var router
    @Environment(\.chatPane) private var chatPane
    @EnvironmentObject private var env: AppEnvironment
    @EnvironmentObject private var avatars: AvatarService
    @StateObject private var viewModel: ContactInfoViewModel
    @State private var showsRemoveAlert = false
    @State private var showsBlockAlert = false
    @State private var showsUnblockAlert = false

    init(viewModel: ContactInfoViewModel) {
        _viewModel = StateObject(wrappedValue: viewModel)
    }

    var body: some View {
        Form {
            profileSection
            sharingSection
            statusSection
            resourcesSection
            attachmentsSection
            encryptionSection
            actionsSection
        }
        .background(SharedStyle.Colors.Background.light)
        .sharedTopBar(
            title: String(localized: .contactInfoTitle),
            leading: {
                SharedTopBarButton(
                    image: Image(systemName: "chevron.left"),
                    action: {
                        router.dismissScreen()
                    }
                )
            }
        )
        .task {
            await viewModel.activate()
            await avatars.request(viewModel.peerJID, account: viewModel.owner)
        }
        .onDisappear {
            viewModel.stop()
        }
        .onChange(of: viewModel.didRemoveContact) { _, didRemove in
            guard didRemove else { return }
            router.dismissScreen()
        }
        .alert(
            String(localized: .globalError),
            isPresented: Binding(
                get: { viewModel.errorMessage != nil },
                set: { if !$0 { viewModel.errorMessage = nil } }
            )
        ) {
            Button(.globalOk, role: .cancel) {}
        } message: {
            Text(viewModel.errorMessage ?? "")
        }
        .alert(String(localized: .contactInfoRemoveTitle), isPresented: $showsRemoveAlert) {
            Button(.globalCancel, role: .cancel) {}
            Button(String(localized: .contactInfoRemoveTitle), role: .destructive) {
                Task {
                    await viewModel.removeContact()
                }
            }
        } message: {
            Text(.contactInfoRemoveMessage)
        }
        .alert(String(localized: "Contacts.Action.block"), isPresented: $showsBlockAlert) {
            Button(.globalCancel, role: .cancel) {}
            Button(String(localized: "Contacts.Action.block"), role: .destructive) {
                Task {
                    await viewModel.block()
                }
            }
        } message: {
            Text(String(
                localized: "Contacts.Block.message",
                defaultValue: "\(viewModel.displayName) will not be able to message or call you."
            ))
        }
        .alert(String(localized: "Contacts.Action.unblock", defaultValue: "Unblock contact"), isPresented: $showsUnblockAlert) {
            Button(.globalCancel, role: .cancel) {}
            Button(String(localized: .settingsAccountBlockingUnblock)) {
                Task {
                    await viewModel.unblock()
                }
            }
        } message: {
            Text(String(
                localized: "Contacts.Unblock.message",
                defaultValue: "\(viewModel.displayName) will be able to message and call you again."
            ))
        }
    }
}

private extension ContactInfoScreen {
    var profileSection: some View {
        Section {
            SharedProfileHeader(
                name: viewModel.displayName,
                editValue: viewModel.rosterName,
                jid: viewModel.peerJID.rawValue,
                isEditable: viewModel.canEditRoster,
                isWorking: viewModel.isWorking,
                onSave: { name in
                    viewModel.rosterName = name
                    Task {
                        await viewModel.saveRosterName()
                    }
                },
                onCopy: {
                    UIPasteboard.general.string = viewModel.peerJID.rawValue
                    router.showStatusToast(.normal(
                        iconName: "document.on.document",
                        title: String(localized: .contactInfoCopyJidConfirmation)
                    ))
                },
                avatar: {
                    SharedAvatarView(
                        iconType: avatars.iconType(for: viewModel.peerJID, account: viewModel.owner),
                        iconSize: .profile,
                        letterSource: viewModel.displayName
                    )
                    .contextMenu {
                        Button(String(localized: "Contacts.Action.refreshAvatar", defaultValue: "Refresh avatar"), systemImage: "arrow.clockwise") {
                            Task {
                                await avatars.refresh(viewModel.peerJID, account: viewModel.owner)
                            }
                        }
                    }
                },
                actions: {
                    VStack(spacing: SharedStyle.Spacing.small) {
                        if let own = viewModel.selfDescribedName {
                            Text(String(localized: "ContactInfo.selfName", defaultValue: "Calls themselves \(own)"))
                                .font(SharedStyle.Fonts.body3)
                                .foregroundStyle(SharedStyle.Colors.Text.sub)
                        }
                        if viewModel.isBlocked {
                            Label(String(localized: "Contacts.Status.blocked", defaultValue: "Blocked"), systemImage: "hand.raised.fill")
                                .font(SharedStyle.Fonts.body3)
                                .foregroundStyle(SharedStyle.Colors.Status.red)
                        }
                        headerActions
                    }
                }
            )
        }
        .listRowBackground(Color.clear)
    }

    var headerActions: some View {
        HStack(spacing: SharedStyle.Spacing.default) {
            SharedTopBarButton(
                image: Image(systemName: "message.fill"),
                action: openChat
            )

            if env.calls != nil {
                SharedTopBarButton(
                    image: Image(systemName: "phone.fill"),
                    isEnabled: viewModel.canCall
                ) {
                    startCall(video: false)
                }

                SharedTopBarButton(
                    image: Image(systemName: "video.fill"),
                    isEnabled: viewModel.canCall
                ) {
                    startCall(video: true)
                }
            }
        }
    }

    @ViewBuilder
    var sharingSection: some View {
        if !viewModel.isSelf {
            Section(String(localized: .contactInfoPresenceSection)) {
                Text(viewModel.sharingNote)
                    .font(SharedStyle.Fonts.body3)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)

                if viewModel.hasIncomingRequest {
                    Text(String(localized: .contactsSubscriptionIncoming))
                        .font(SharedStyle.Fonts.body3)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)

                    Button(String(localized: .contactsSubscriptionApprove), systemImage: "checkmark") {
                        Task {
                            await viewModel.approveSubscription()
                        }
                    }
                    .disabled(!viewModel.canWrite)

                    Button(String(localized: .contactsSubscriptionReject), systemImage: "xmark", role: .destructive) {
                        Task {
                            await viewModel.denySubscription()
                        }
                    }
                    .disabled(!viewModel.canWrite)
                }

                if viewModel.canRequestSubscription {
                    Button(
                        viewModel.isInRoster
                            ? String(localized: "ContactInfo.action.askStatus", defaultValue: "Ask to see their status")
                            : String(localized: "ContactInfo.action.sendRequest", defaultValue: "Send contact request"),
                        systemImage: "person.badge.plus"
                    ) {
                        Task {
                            await viewModel.requestSubscription()
                        }
                    }
                    .disabled(!viewModel.canWrite)
                }

                if viewModel.sharesPresence {
                    Button(String(localized: .contactsSubscriptionStopSharing), systemImage: "person.badge.minus", role: .destructive) {
                        Task {
                            await viewModel.denySubscription()
                        }
                    }
                    .disabled(!viewModel.canWrite)
                }
            }
        }
    }

    var statusSection: some View {
        Section {
            SharedListAttributedRow(
                leadingItem: {
                    Image(systemName: "network")
                        .font(SharedStyle.Fonts.head2semibold)
                },
                title: String(localized: .contactInfoPresenceStatus),
                role: .normal,
                trailingItem: {
                    Text(viewModel.presenceTitle)
                        .foregroundColor(SharedStyle.Colors.Text.sub)
                }
            )

            if let status = viewModel.presenceStatus {
                SharedListAttributedRow(
                    leadingItem: {
                        Image(systemName: "text.bubble")
                            .font(SharedStyle.Fonts.head2semibold)
                    },
                    title: String(localized: .contactInfoPresenceMessage),
                    role: .normal,
                    trailingItem: {
                        Text(status)
                            .foregroundColor(SharedStyle.Colors.Text.sub)
                            .multilineTextAlignment(.trailing)
                    }
                )
            }

            SharedListAttributedRow(
                leadingItem: {
                    Image(systemName: "person.2")
                        .font(SharedStyle.Fonts.head2semibold)
                },
                title: String(localized: "ContactInfo.account"),
                role: .normal,
                trailingItem: {
                    Text(viewModel.owner.rawValue)
                        .foregroundColor(SharedStyle.Colors.Text.sub)
                }
            )
        }
    }

    var resourcesSection: some View {
        Section(String(localized: .contactInfoResourcesSection)) {
            if viewModel.resources.isEmpty {
                HStack {
                    Image(systemName: "iphone.slash.circle")
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                        .font(SharedStyle.Fonts.head2semibold)
                    Text(.contactInfoResourcesEmpty)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                }
            } else {
                ForEach(viewModel.resources) { resource in
                    HStack {
                        Image(systemName: "iphone")
                            .font(SharedStyle.Fonts.head2semibold)
                        VStack(alignment: .leading, spacing: SharedStyle.Spacing.small) {
                            Text(resource.resource.isEmpty ? viewModel.peerJID.rawValue : resource.resource)
                                .font(SharedStyle.Fonts.body2)
                            HStack {
                                Text(viewModel.presenceTitle(resource.show))
                                Spacer()
                                Text("\(String(localized: .contactInfoResourcesPriority)) : \(resource.priority)")
                            }
                            .font(SharedStyle.Fonts.body3)
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                            if let status = resource.status, !status.isEmpty {
                                Text(status)
                                    .font(SharedStyle.Fonts.body3)
                                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                            }
                        }
                    }
                }
            }
        }
    }

    var attachmentsSection: some View {
        Section {
            SharedListAttributedRow(
                iconName: "photo.on.rectangle.angled",
                title: String(localized: .contactInfoAttachmentsTitle),
                actionIconType: .app,
                action: {
                    router.showScreen(.push) { _ in
                        ContactAttachmentsScreen(viewModel: .init(
                            appEnv: env,
                            owner: viewModel.owner,
                            peerJID: viewModel.peerJID
                        ))
                    }
                }
            )
        }
    }

    @ViewBuilder
    var encryptionSection: some View {
        if viewModel.supportsOMEMO {
            Section(String(localized: .contactInfoEncryptionSection)) {
                SharedOMEMODeviceListView(
                    env: env,
                    owner: viewModel.owner,
                    peer: viewModel.peerJID
                )
            }
        }
    }

    var actionsSection: some View {
        Section {
            SharedListAttributedRow(
                iconName: "message",
                title: String(localized: .contactsActionSendMessage),
                actionIconType: .app,
                action: openChat
            )

            if viewModel.blockingSupported, !viewModel.isSelf {
                if viewModel.isBlocked {
                    SharedListAttributedRow(
                        iconName: "hand.raised.slash",
                        title: String(localized: "Contacts.Action.unblock", defaultValue: "Unblock contact"),
                        action: {
                            showsUnblockAlert = true
                        }
                    )
                    .disabled(!viewModel.canWrite)
                } else {
                    SharedListAttributedRow(
                        iconName: "hand.raised.fill",
                        title: String(localized: "Contacts.Action.block"),
                        role: .destructive,
                        action: {
                            showsBlockAlert = true
                        }
                    )
                    .disabled(!viewModel.canWrite)
                }
            }

            if viewModel.isInRoster {
                SharedListAttributedRow(
                    iconName: "person.slash",
                    title: String(localized: .contactInfoRemoveTitle),
                    role: .destructive,
                    action: {
                        showsRemoveAlert = true
                    }
                )
                .disabled(!viewModel.canEditRoster || viewModel.isWorking)
            }
        }
    }

    func openChat() {
        router.showChat(in: chatPane, owner: viewModel.owner, peer: viewModel.peerJID) {
            ChatScreen(viewModel: .init(
                appEnv: env,
                owner: viewModel.owner,
                peer: viewModel.peerJID,
                displayName: viewModel.displayName
            ))
        }
    }

    func startCall(video: Bool) {
        let peer = viewModel.peerJID
        let owner = viewModel.owner
        Task {
            await env.calls?.startCall(to: peer, account: owner, video: video)
        }
    }
}
