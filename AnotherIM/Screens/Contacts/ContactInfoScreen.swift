import SwiftfulRouting
import SwiftUI
import UIKit

/// The contact details page (porting guide D1), laid out after anotherim-js
/// contact-info.ts: the picture, the name and the chat header's line; the
/// tiles -- Message, Call, Video, Encryption and More; the facts (the
/// address with copy and QR, what their vCard says, where they are
/// online); a request to answer or make; one line about encryption and the
/// chat's media. Their OMEMO keys are on the security sheet the Encryption
/// tile and row open; the less used actions (rename, share, mute, clear
/// history, stop sharing, block, remove) are under More.
struct ContactInfoScreen: View {
    @Environment(\.router) private var router
    @Environment(\.isInfoPanelRoot) private var isInfoPanelRoot
    @Environment(\.chatPane) private var chatPane
    @Environment(\.sharedModal) private var modal
    @EnvironmentObject private var env: AppEnvironment
    @EnvironmentObject private var avatars: AvatarService
    @StateObject private var viewModel: ContactInfoViewModel
    @State private var showsRemoveAlert = false
    @State private var showsBlockAlert = false
    @State private var showsUnblockAlert = false
    @State private var showsClearAlert = false
    @State private var showsStopSharingAlert = false
    @State private var showsRename = false
    @State private var showsQRCode = false
    @State private var nameDraft = ""

    /// The model is made once, with the page: a parent drawn again passes
    /// the expression, not a new model each time (`ChatInfoPage`).
    init(viewModel: @escaping @autoclosure () -> ContactInfoViewModel) {
        _viewModel = StateObject(wrappedValue: viewModel())
    }

    var body: some View {
        Form {
            headerSection
            fieldsSection
            requestSection
            chatSection
        }
        .listSectionSpacing(.compact)
        .contentMargins(.top, SharedStyle.Spacing.halfBig, for: .scrollContent)
        .background(SharedStyle.Colors.Background.light)
        .sharedPageBar(title: String(localized: .contactInfoTitle), peer: barPeer)
        .task {
            await viewModel.activate()
            await avatars.request(viewModel.peerJID, account: viewModel.owner)
        }
        .task {
            await viewModel.omemo?.attach()
        }
        .onDisappear {
            viewModel.stop()
            viewModel.omemo?.detach()
        }
        .onChange(of: viewModel.didRemoveContact) { _, didRemove in
            guard didRemove else { return }
            if isInfoPanelRoot {
                chatPane?.closeInfo()
            } else if let modal {
                modal.close(from: router)
            } else {
                router.dismissScreen()
            }
        }
        .sheet(isPresented: $showsQRCode) {
            ContactAddressQRSheet(name: viewModel.displayName, jid: viewModel.peerJID.rawValue)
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
        .alert(String(localized: "Edit name"), isPresented: $showsRename) {
            TextField(String(localized: .contactInfoDisplayName), text: $nameDraft)
                .textInputAutocapitalization(.words)
            Button(.globalCancel, role: .cancel) {}
            Button(.globalSave) {
                viewModel.rosterName = nameDraft
                Task {
                    await viewModel.saveRosterName()
                }
            }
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
        .alert(String(localized: "ContactInfo.action.clearHistory", defaultValue: "Clear history"), isPresented: $showsClearAlert) {
            Button(.globalCancel, role: .cancel) {}
            Button(String(localized: "ContactInfo.action.clearHistory", defaultValue: "Clear history"), role: .destructive) {
                Task {
                    await viewModel.clearHistory()
                }
            }
        } message: {
            Text(String(
                localized: "ContactInfo.clearHistory.message",
                defaultValue: "The messages with \(viewModel.displayName) are deleted from this device."
            ))
        }
        // As web's contact-info.ts `#stopSharing` asks.
        .alert(String(localized: "ContactInfo.stopSharing.title", defaultValue: "Stop sharing your status?"), isPresented: $showsStopSharingAlert) {
            Button(.globalCancel, role: .cancel) {}
            Button(String(localized: "ContactInfo.stopSharing.confirm", defaultValue: "Stop sharing"), role: .destructive) {
                Task {
                    await viewModel.denySubscription()
                }
            }
        } message: {
            Text(String(
                localized: "ContactInfo.stopSharing.message",
                defaultValue: "\(viewModel.displayName) will no longer see when you are online or your status message. They can ask again later."
            ))
        }
    }
}

// MARK: - Sections

private extension ContactInfoScreen {
    /// The contact as the chat header shows them, for the bar once the page has scrolled.
    var barPeer: SharedPagePeer {
        SharedPagePeer(
            name: viewModel.displayName,
            line: .contact(
                presence: ContactInfoViewModel.headerLine(viewModel.peerPresence.line, lastSeen: viewModel.lastSeen),
                isTyping: false,
                isBlocked: viewModel.isBlocked
            ),
            avatar: AnyView(SharedAvatarView(
                iconType: avatars.iconType(for: viewModel.peerJID, account: viewModel.owner),
                iconSize: .small,
                letterSource: viewModel.displayName
            ))
        )
    }

    var headerSection: some View {
        Section {
            VStack(spacing: SharedStyle.Spacing.big) {
                ContactInfoHeader(
                    presence: viewModel.peerPresence,
                    name: viewModel.displayName,
                    lastSeen: viewModel.lastSeen,
                    isBlocked: viewModel.isBlocked,
                    isEditable: viewModel.canEditRoster,
                    onRename: rename,
                    avatar: {
                        SharedAvatarView(
                            iconType: avatars.iconType(for: viewModel.peerJID, account: viewModel.owner),
                            iconSize: .large,
                            letterSource: viewModel.displayName
                        )
                        .contextMenu {
                            refreshAvatarButton
                        }
                    }
                )
                tiles
            }
            .listRowInsets(EdgeInsets())
        }
        .listRowBackground(Color.clear)
    }

    /// Five tiles share a phone's width, so their captions stop growing a little above the default size.
    var tiles: some View {
        HStack(spacing: SharedStyle.Spacing.halfBig) {
            Button(action: openChat) {
                ContactActionTileLabel(systemImage: "message.fill", title: String(localized: "Chat.card.contact.message", defaultValue: "Message"))
            }
            .buttonStyle(ContactActionTileStyle())

            if env.calls != nil, !viewModel.isSelf {
                Button {
                    startCall(video: false)
                } label: {
                    ContactActionTileLabel(systemImage: "phone.fill", title: String(localized: "ContactInfo.tile.call", defaultValue: "Call"))
                }
                .buttonStyle(ContactActionTileStyle())
                .disabled(!viewModel.canCall)

                Button {
                    startCall(video: true)
                } label: {
                    ContactActionTileLabel(systemImage: "video.fill", title: String(localized: .contactInfoActionVideoCall))
                }
                .buttonStyle(ContactActionTileStyle())
                .disabled(!viewModel.canCall)
            }

            if let omemo = viewModel.omemo {
                ContactEncryptionTile(model: omemo, action: showEncryption)
            }

            Menu {
                moreMenu
            } label: {
                ContactActionTileLabel(systemImage: "ellipsis", title: String(localized: "ContactInfo.tile.more", defaultValue: "More"))
            }
            .buttonStyle(ContactActionTileStyle())
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    /// The facts: the address first, with copy and QR; then what their card
    /// says and where they are online. The sharing note under them.
    var fieldsSection: some View {
        Section {
            ContactFieldRow(
                caption: String(localized: "ContactInfo.field.address", defaultValue: "XMPP address"),
                value: viewModel.peerJID.rawValue,
                onCopy: copyAddress,
                trailing: {
                    HStack(spacing: SharedStyle.Spacing.big) {
                        Button(action: copyAddress) {
                            Image(systemName: "document.on.document")
                        }
                        .accessibilityLabel(String(localized: .chatMessageActionsCopy))

                        Button {
                            showsQRCode = true
                        } label: {
                            Image(systemName: "qrcode")
                        }
                        .accessibilityLabel(String(localized: "ContactInfo.qr.show", defaultValue: "Show QR code"))
                    }
                    .buttonStyle(.borderless)
                    .font(SharedStyle.Fonts.icon)
                    .foregroundStyle(SharedStyle.Colors.Elements.active)
                }
            )

            ForEach(viewModel.profileFields) { field in
                ContactFieldRow(caption: field.caption, value: field.value, link: field.link) {
                    copy(field.value)
                }
            }

            if viewModel.showsAccount {
                ContactFieldRow(caption: String(localized: "ContactInfo.account"), value: viewModel.owner.rawValue) {
                    copy(viewModel.owner.rawValue)
                }
            }
        } footer: {
            if !viewModel.isSelf {
                Text(viewModel.sharingNote)
            }
        }
    }

    /// Their request to answer, or ours to make; nothing once both are settled.
    @ViewBuilder
    var requestSection: some View {
        if !viewModel.isSelf, viewModel.hasIncomingRequest || viewModel.canRequestSubscription {
            Section {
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
            }
        }
    }

    /// One line about encryption, and the chat's media.
    var chatSection: some View {
        Section {
            if let omemo = viewModel.omemo {
                ContactEncryptionRow(model: omemo, action: showEncryption)
            }

            SharedListAttributedRow(
                iconName: "photo.on.rectangle.angled",
                title: String(localized: .contactInfoAttachmentsTitle),
                actionIconType: .app,
                action: showAttachments
            )
        }
    }

    // MARK: - More

    /// What the page does less often (the web's More menu and last card).
    @ViewBuilder
    var moreMenu: some View {
        if viewModel.canEditRoster {
            Button(String(localized: "Edit name"), systemImage: "pencil", action: rename)
        }

        if let address = URL(string: "xmpp:\(viewModel.peerJID.rawValue)") {
            ShareLink(item: address) {
                Label(String(localized: "ContactInfo.action.share", defaultValue: "Share contact"), systemImage: "square.and.arrow.up")
            }
        }

        MuteMenuContent(
            isMuted: viewModel.isMuted,
            onMute: { choice in
                Task {
                    await viewModel.mute(choice)
                }
            },
            onUnmute: {
                Task {
                    await viewModel.unmute()
                }
            }
        )

        refreshAvatarButton

        Section {
            if viewModel.sharesPresence {
                Button(String(localized: .contactsSubscriptionStopSharing), systemImage: "person.badge.minus", role: .destructive) {
                    showsStopSharingAlert = true
                }
                .disabled(!viewModel.canWrite)
            }

            Button(String(localized: "ContactInfo.action.clearHistory", defaultValue: "Clear history"), systemImage: "trash", role: .destructive) {
                showsClearAlert = true
            }

            if viewModel.blockingSupported, !viewModel.isSelf {
                if viewModel.isBlocked {
                    Button(String(localized: "Contacts.Action.unblock", defaultValue: "Unblock contact"), systemImage: "hand.raised.slash") {
                        showsUnblockAlert = true
                    }
                    .disabled(!viewModel.canWrite)
                } else {
                    Button(String(localized: "Contacts.Action.block"), systemImage: "hand.raised.fill", role: .destructive) {
                        showsBlockAlert = true
                    }
                    .disabled(!viewModel.canWrite)
                }
            }

            if viewModel.isInRoster {
                Button(String(localized: .contactInfoRemoveTitle), systemImage: "person.slash", role: .destructive) {
                    showsRemoveAlert = true
                }
                .disabled(!viewModel.canEditRoster || viewModel.isWorking)
            }
        }
    }

    var refreshAvatarButton: some View {
        Button(String(localized: "Contacts.Action.refreshAvatar", defaultValue: "Refresh avatar"), systemImage: "arrow.clockwise") {
            Task {
                await avatars.refresh(viewModel.peerJID, account: viewModel.owner)
            }
        }
    }

    // MARK: - Actions

    func rename() {
        nameDraft = viewModel.rosterName
        showsRename = true
    }

    func copyAddress() {
        UIPasteboard.general.string = viewModel.peerJID.rawValue
        router.showStatusToast(.normal(
            iconName: "document.on.document",
            title: String(localized: .contactInfoCopyJidConfirmation)
        ))
    }

    func copy(_ value: String) {
        UIPasteboard.general.string = value
        router.showStatusToast(.normal(
            iconName: "document.on.document",
            title: String(localized: .chatCardCopied)
        ))
    }

    /// The chat, on the window: out of the modal first where the page is in one.
    func openChat() {
        let (owner, peer, name) = (viewModel.owner, viewModel.peerJID, viewModel.displayName)
        router.leaveModal(modal) { [env, chatPane] router in
            router.showChat(in: chatPane, owner: owner, peer: peer, .init(appEnv: env, owner: owner, peer: peer, displayName: name))
        }
    }

    func showEncryption() {
        router.showScreen(.fullScreenCover) { _ in
            ChatOMEMOSecuritySheet(
                env: env,
                owner: viewModel.owner,
                peer: viewModel.peerJID
            )
        }
    }

    func showAttachments() {
        router.showScreen(.push) { _ in
            ContactAttachmentsScreen(viewModel: .init(
                appEnv: env,
                owner: viewModel.owner,
                peerJID: viewModel.peerJID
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
