import SwiftfulRouting
import SwiftUI
import UIKit

/// The contact details page (porting guide D1), laid out after anotherim-js
/// contact-info.ts `#personPage`, top to bottom: the picture, the name with
/// its presence dot and the chat header's line; the tiles -- Open chat,
/// Call, Encryption and More; "Only devices with modern encryption" while
/// the chat is encrypted; the facts (the address with copy and QR, what
/// their vCard says, the time it is there, the devices they are online
/// on); what each of you sees of the other's status, as switches; the
/// chat's media; and Remove contact, Block and Report…, last. The Encryption tile
/// opens their OMEMO keys in a modal of their own (`showEncryption`); the
/// less used actions (rename, video call, share, mute, refresh the
/// picture, clear history) are under More.
struct ContactInfoScreen: View {
    @Environment(\.router) private var router
    @Environment(\.isInfoPanelRoot) private var isInfoPanelRoot
    @Environment(\.chatPane) private var chatPane
    @Environment(\.sharedModal) private var modal
    @Environment(\.isWideWindow) private var isWideWindow
    @EnvironmentObject private var env: AppEnvironment
    @EnvironmentObject private var avatars: AvatarService
    @StateObject private var viewModel: ContactInfoViewModel
    @State private var showsRemoveAlert = false
    @State private var showsBlockAlert = false
    @State private var showsUnblockAlert = false
    @State private var showsClearAlert = false
    @State private var showsStopSharingAlert = false
    @State private var showsStopSeeingAlert = false
    @State private var showsRename = false
    @State private var showsQRCode = false
    @State private var reportRequest: ReportRequest?
    @State private var nameDraft = ""

    /// The model is made once, with the page: a parent drawn again passes
    /// the expression, not a new model each time (`ChatInfoPage`).
    init(viewModel: @escaping @autoclosure () -> ContactInfoViewModel) {
        _viewModel = StateObject(wrappedValue: viewModel())
    }

    var body: some View {
        Form {
            headerSection
            modernOnlySection
            fieldsSection
            sharingSection
            mediaSection
            lastSection
        }
        .listSectionSpacing(.compact)
        .contentMargins(.top, SharedStyle.Spacing.halfBig, for: .scrollContent)
        .background(SharedStyle.Colors.Background.light)
        .sharedPageBar(title: String(localized: .contactInfoTitle), peer: barPeer)
        .task {
            await viewModel.activate()
            await avatars.watch(viewModel.peerJID, account: viewModel.owner)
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
        .reportSheet($reportRequest)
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
        .alert(String(localized: "ContactInfo.stopSeeing.title", defaultValue: "Stop seeing their status?"), isPresented: $showsStopSeeingAlert) {
            Button(.globalCancel, role: .cancel) {}
            Button(String(localized: "ContactInfo.stopSeeing.confirm", defaultValue: "Stop seeing"), role: .destructive) {
                Task {
                    await viewModel.stopSeeing()
                }
            }
        } message: {
            Text(String(
                localized: "ContactInfo.stopSeeing.message",
                defaultValue: "You will no longer see when \(viewModel.displayName) is online. You can ask again later."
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

    /// The tiles (contact-info.ts `#personPage`): Open chat, Call, Encryption
    /// and More. Four share a phone's width, so their captions stop growing
    /// a little above the default size.
    var tiles: some View {
        HStack(spacing: SharedStyle.Spacing.halfBig) {
            Button(action: openChat) {
                ContactActionTileLabel(systemImage: "message.fill", title: String(localized: "ContactInfo.tile.openChat", defaultValue: "Open chat"))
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
            .accessibilityIdentifier("contact.tile.more")
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    /// The chat's OMEMO mode as one switch while it is encrypted (views/modern-only.ts).
    @ViewBuilder
    var modernOnlySection: some View {
        if let omemo = viewModel.omemo, omemo.chatState?.enabled == true {
            Section {
                ContactModernOnlyRow(model: omemo, isOnline: viewModel.connection.permitsOnlineActions) { message in
                    router.showStatusToast(.warning(title: message))
                }
            }
        }
    }

    /// The facts: the address with copy and QR; what their card says; the
    /// time it is there; the devices they are online on.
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

            if let time = viewModel.localTime {
                TimelineView(.everyMinute) { context in
                    ContactFieldRow(
                        caption: String(localized: "ContactInfo.field.localTime", defaultValue: "Local time"),
                        value: time.text(now: context.date)
                    ) {
                        copy(time.text(now: context.date))
                    }
                }
            }

            if !viewModel.devices.isEmpty {
                ContactDevicesRow(devices: viewModel.devices)
            }

            if viewModel.showsAccount {
                ContactFieldRow(caption: String(localized: "ContactInfo.account"), value: viewModel.owner.rawValue) {
                    copy(viewModel.owner.rawValue)
                }
            }
        }
    }

    /// What each of you sees of the other's status (contact-info.ts
    /// `#sharingCard`): for a contact two switches, for someone never added
    /// the contact request, and sharing ours when they ask.
    @ViewBuilder
    var sharingSection: some View {
        if !viewModel.isSelf, viewModel.supportsOMEMO {
            Section {
                VStack(alignment: .leading, spacing: 2) {
                    Text(viewModel.isInRoster
                        ? String(localized: "ContactInfo.sharing.inContacts", defaultValue: "In your contacts")
                        : String(localized: "ContactInfo.sharing.notInContacts", defaultValue: "Not in your contacts"))
                        .font(SharedStyle.Fonts.body2semibold)
                        .foregroundStyle(SharedStyle.Colors.Text.main)
                    Text(viewModel.isInRoster
                        ? viewModel.sharingNote
                        : String(localized: "ContactInfo.sharing.stranger", defaultValue: "You have a conversation with them but have never added them."))
                        .font(SharedStyle.Fonts.body3)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                }
                .padding(.vertical, SharedStyle.Spacing.small)

                if viewModel.isInRoster {
                    seeTheirStatusToggle
                    allowMyStatusToggle
                } else {
                    if viewModel.hasOutgoingRequest {
                        Text(String(localized: "ContactInfo.sharing.requestSent", defaultValue: "Request sent"))
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                    } else {
                        Button(String(localized: "ContactInfo.action.sendRequest", defaultValue: "Send contact request")) {
                            Task { await viewModel.requestSubscription() }
                        }
                        .disabled(!viewModel.canWrite)
                    }
                    if viewModel.hasIncomingRequest {
                        allowMyStatusToggle
                    }
                }

                if viewModel.hasIncomingRequest {
                    Button(String(localized: .contactsSubscriptionReject), role: .destructive) {
                        Task { await viewModel.denySubscription() }
                    }
                    .disabled(!viewModel.canWrite)
                }
            }
        }
    }

    var seeTheirStatusToggle: some View {
        Toggle(isOn: Binding(
            get: { viewModel.seesTheirStatus },
            set: { on in
                if on || viewModel.isAskingToSee {
                    Task { await viewModel.setSeesTheirStatus(on) }
                } else {
                    showsStopSeeingAlert = true
                }
            }
        )) {
            Text(String(localized: "ContactInfo.sharing.seeTheirs", defaultValue: "See their status"))
            if viewModel.isAskingToSee {
                Text(String(localized: "ContactInfo.sharing.requestSent", defaultValue: "Request sent"))
            }
        }
        .tint(SharedStyle.Colors.Elements.active)
        .disabled(!viewModel.canWrite)
    }

    var allowMyStatusToggle: some View {
        Toggle(isOn: Binding(
            get: { viewModel.allowsMyStatus },
            set: { on in
                if on {
                    Task { await viewModel.allowMyStatus() }
                } else {
                    showsStopSharingAlert = true
                }
            }
        )) {
            Text(String(localized: "ContactInfo.sharing.allowMine", defaultValue: "Allow them to see my status"))
            if let subtitle = viewModel.shareSubtitle {
                Text(subtitle)
            }
        }
        .tint(SharedStyle.Colors.Elements.active)
        .disabled(!viewModel.canWrite)
    }

    /// The chat's media.
    var mediaSection: some View {
        Section {
            SharedListAttributedRow(
                iconName: "photo.on.rectangle.angled",
                title: String(localized: .contactInfoAttachmentsTitle),
                actionIconType: .app,
                action: showAttachments
            )
        }
    }

    /// Remove contact, Block or Unblock and Report…, last, as Telegram ends its page (contact-info.ts `#lastCard`).
    @ViewBuilder
    var lastSection: some View {
        let blocks = viewModel.blockingSupported && !viewModel.isSelf
        if viewModel.isInRoster || blocks {
            Section {
                if viewModel.isInRoster {
                    Button(String(localized: "ContactInfo.action.removeContact", defaultValue: "Remove contact…"), systemImage: "person.slash", role: .destructive) {
                        showsRemoveAlert = true
                    }
                    .disabled(!viewModel.canEditRoster || viewModel.isWorking)
                }
                if blocks {
                    if viewModel.isBlocked {
                        Button(String(localized: "Contacts.Action.unblock", defaultValue: "Unblock contact"), systemImage: "hand.raised.slash") {
                            showsUnblockAlert = true
                        }
                        .disabled(!viewModel.canWrite)
                    } else {
                        Button(String(localized: "ContactInfo.action.block", defaultValue: "Block…"), systemImage: "hand.raised.fill", role: .destructive) {
                            showsBlockAlert = true
                        }
                        .disabled(!viewModel.canWrite)
                    }
                    Button(String(localized: "Report.action", defaultValue: "Report…"), systemImage: "exclamationmark.bubble", role: .destructive) {
                        reportRequest = ReportTarget.person(viewModel.peerJID, name: viewModel.displayName, account: viewModel.owner)
                            .map(ReportRequest.report)
                    }
                    .disabled(!viewModel.canWrite)
                }
            }
        }
    }
}

// MARK: - More and the actions

private extension ContactInfoScreen {
    /// What the page does less often (the web's More menu).
    @ViewBuilder
    var moreMenu: some View {
        if viewModel.canEditRoster {
            Button(String(localized: "Edit name"), systemImage: "pencil", action: rename)
        }

        if env.calls != nil, !viewModel.isSelf {
            Button(String(localized: .contactInfoActionVideoCall), systemImage: "video") {
                startCall(video: true)
            }
            .disabled(!viewModel.canCall)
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
            Button(String(localized: "ContactInfo.action.clearHistory", defaultValue: "Clear history"), systemImage: "trash", role: .destructive) {
                showsClearAlert = true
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

    /// Their OMEMO keys: over the window beside the panel, or in place of this page's sheet on a phone.
    func showEncryption() {
        router.showEncryption(.contact(owner: viewModel.owner, peer: viewModel.peerJID), env: env, from: modal, isWideWindow: isWideWindow)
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
