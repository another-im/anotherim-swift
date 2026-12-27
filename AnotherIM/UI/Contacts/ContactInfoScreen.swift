import SwiftfulRouting
import SwiftUI
import UIKit

/// A contact's card (web's contact-info.ts `#personPage`) on the kit: the picture, the name with the presence dot and
/// the chat header's line; the actions Open chat, Call, Encryption and More; the facts (the address with copy and QR,
/// the card, their local time, their devices, the account); what each side sees of the other's status; Remove, Block;
/// the chat's media at the foot.
/// The bar takes their name once the head has scrolled away.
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
    @State private var blockQuestion: BlockQuestion?
    @State private var showsClearAlert = false
    @State private var showsStopSharingAlert = false
    @State private var showsStopSeeingAlert = false
    @State private var showsRename = false
    @State private var showsOfflineCall = false
    @State private var showsQRCode = false
    @State private var startsSecret = false
    @State private var network: ChatNetwork?
    @State private var secretDevices: SecretDevices?
    @State private var nameDraft = ""
    @State private var sharing: AttachmentFileItem?
    @State private var media = ContactMediaShown()
    /// what the open chat holds, for a report's ids
    private let messages: () -> [TackyMessage]

    /// made once, with the page: a parent drawn again passes the expression, not a new model
    init(viewModel: @escaping @autoclosure () -> ContactInfoViewModel, messages: @escaping () -> [TackyMessage] = { [] }) {
        self.messages = messages
        _viewModel = StateObject(wrappedValue: viewModel())
    }

    var body: some View {
        KitForm {
            headSection
            factsSection
            if !isThroughGateway { secretSection }
            sharingSection
            lastSection
            ContactMediaSection(
                env: env, owner: viewModel.owner, peer: viewModel.peerJID, peerName: viewModel.displayName,
                autoFetches: viewModel.isInRoster, shown: $media
            )
        }
        .contactMediaCovers($media)
        .listSectionSpacing(.compact)
        .scrollContentBackground(.hidden)
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .kitPageChrome(String(localized: .contactInfoTitle), peer: barPeer)
        .task {
            await viewModel.activate()
            await avatars.watch(viewModel.peerJID, account: viewModel.owner)
        }
        .task {
            await viewModel.omemo?.attach()
        }
        .task {
            network = await avatars.network(of: viewModel.peerJID, account: viewModel.owner)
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
        .sharedSheet(isPresented: $showsQRCode) {
            ContactAddressQRSheet(name: viewModel.displayName, jid: viewModel.peerJID.rawValue)
        }
        .sharedSheet(item: $secretDevices) { devices in
            SecretDeviceSheet(name: viewModel.displayName, devices: devices.list) { device in
                startSecret { try await $0.otrStart($1, jid: "\($2)/\(device.resource)") }
            }
        }
        .blockQuestion($blockQuestion)
        .sheet(item: $sharing) { item in
            KitActivitySheet(items: [item.url])
        }
        .modifier(ContactInfoAlerts(
            viewModel: viewModel,
            showsRemoveAlert: $showsRemoveAlert,
            showsClearAlert: $showsClearAlert,
            showsStopSharingAlert: $showsStopSharingAlert,
            showsStopSeeingAlert: $showsStopSeeingAlert,
            showsRename: $showsRename,
            nameDraft: $nameDraft,
            keepsHistory: env.privacySettings.isOn(.preserveHistory)
        ))
        .alert(CallReach.offlineQuestion(viewModel.displayName), isPresented: $showsOfflineCall) {
            Button(.globalCancel, role: .cancel) {}
            Button(String(localized: "ContactInfo.tile.call")) {
                startCall()
            }
        }
    }
}

// MARK: - Sections

private extension ContactInfoScreen {
    var line: PersonLine {
        ContactInfoViewModel.headerLine(viewModel.peerPresence.line, lastSeen: viewModel.lastSeen)
    }

    var barPeer: KitPagePeer {
        KitPagePeer(
            name: viewModel.displayName,
            line: .contact(presence: line, isTyping: false, isBlocked: viewModel.isBlocked),
            avatar: AnyView(KitAvatar(avatars: avatars, jid: viewModel.peerJID, account: viewModel.owner, size: .small, name: viewModel.displayName))
        )
    }

    var headSection: some View {
        Section {
            KitProfileHead(
                name: viewModel.displayName,
                editValue: viewModel.rosterName,
                onSave: viewModel.canEditRoster ? { name in
                    viewModel.rosterName = name
                    Task { await viewModel.saveRosterName() }
                } : nil,
                picture: {
                    KitAvatar(avatars: avatars, jid: viewModel.peerJID, account: viewModel.owner, size: .large, name: viewModel.displayName)
                        .kitHoldMenu { [refreshAvatarItem] }
                },
                below: {
                    VStack(spacing: SharedStyle.Space.x16) {
                        presenceLine
                        actions
                    }
                }
            )
        }
    }

    @ViewBuilder
    var presenceLine: some View {
        if viewModel.isBlocked {
            Label(String(localized: "Contacts.Status.blocked", defaultValue: "Blocked"), systemImage: "hand.raised")
                .font(SharedStyle.Fonts.subheadline)
                .foregroundStyle(SharedStyle.Colors.Status.red)
        } else if !line.text.isEmpty {
            HStack(spacing: SharedStyle.Space.x6) {
                if ContactInfoHeader<EmptyView>.showsDot(line.tone) {
                    KitPresenceDot(show: line.tone, ring: .clear)
                }
                Text(line.text)
                    .font(SharedStyle.Fonts.subheadline)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                    .lineLimit(3)
            }
        }
    }

    /// Open chat, Call, Encryption and More: four share a phone's width, so their words stop growing a little past
    /// the default size
    var actions: some View {
        HStack(spacing: SharedStyle.Space.x8) {
            KitActionButton(systemImage: "message", title: String(localized: "ContactInfo.tile.openChat", defaultValue: "Open chat"), action: openChat)
            if env.calls != nil, !viewModel.isSelf {
                KitActionButton(systemImage: "phone", title: String(localized: "ContactInfo.tile.call", defaultValue: "Call")) {
                    call()
                }
                .disabled(viewModel.isBlocked)
                .opacity(viewModel.callReach == .ready && !viewModel.isBlocked ? 1 : SharedStyle.Dim.muted)
                .accessibilityHint(callHint)
            }
            if let omemo = viewModel.omemo {
                ContactEncryptionAction(model: omemo, action: showEncryption)
            }
            KitMenuButton(entries: { moreMenu }, identifier: "contact.tile.more", label: {
                KitActionFace(systemImage: "ellipsis", title: String(localized: "ContactInfo.tile.more", defaultValue: "More"))
            })
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .fixedSize(horizontal: false, vertical: true)
    }

    var factsSection: some View {
        Section {
            KitFactRow(
                caption: String(localized: "ContactInfo.field.address", defaultValue: "XMPP address"),
                value: viewModel.peerJID.rawValue,
                isAddress: true,
                onCopy: copyAddress
            ) {
                KitBarButton(systemImage: "document.on.document", label: String(localized: .chatMessageActionsCopy), action: copyAddress)
                KitBarButton(systemImage: "qrcode", label: String(localized: "ContactInfo.qr.show", defaultValue: "Show QR code")) {
                    showsQRCode = true
                }
            }
            ForEach(viewModel.profileFields) { field in
                KitFactRow(caption: field.caption, value: field.value, link: field.link) { copy(field.value) }
            }
            if let time = viewModel.localTime {
                TimelineView(.everyMinute) { context in
                    KitFactRow(caption: String(localized: "ContactInfo.field.localTime", defaultValue: "Local time"), value: time.text(now: context.date)) {
                        copy(time.text(now: context.date))
                    }
                }
            }
            if !viewModel.devices.isEmpty {
                ContactDevicesRow(devices: viewModel.devices)
            }
            if viewModel.showsAccount {
                KitFactRow(caption: String(localized: "ContactInfo.account"), value: viewModel.owner.rawValue) { copy(viewModel.owner.rawValue) }
            }
        }
    }

    /// whichever the network: no otr goes through a gateway (secret-chats.ts `secretOptions`)
    var isThroughGateway: Bool {
        (network ?? GatewayDomains.shared.knownNetwork(of: viewModel.peerJID.rawValue, acc: viewModel.owner.rawValue)) != nil
    }

    var secretSection: some View {
        KitSection {
            KitActionRow(title: SecretWords.start, systemImage: "lock.fill", isWorking: startsSecret, action: askSecret)
                .accessibilityIdentifier("contact.secret")
        }
    }

    /// the chat's pictures, files and links, on their own page
    /// what each side sees of the other's status (web's `#sharingCard`): for a contact two switches, for someone
    /// never added the request, and sharing ours when they ask
    @ViewBuilder
    var sharingSection: some View {
        if !viewModel.isSelf, viewModel.supportsOMEMO {
            KitSection(
                title: viewModel.isInRoster
                    ? String(localized: "ContactInfo.sharing.inContacts", defaultValue: "In your contacts")
                    : String(localized: "ContactInfo.sharing.notInContacts", defaultValue: "Not in your contacts"),
                note: viewModel.isInRoster ? viewModel.sharingNote : nil
            ) {
                if viewModel.isInRoster {
                    seeTheirStatusToggle
                    allowMyStatusToggle
                } else {
                    if viewModel.hasOutgoingRequest {
                        KitRow(String(localized: "ContactInfo.sharing.requestSent", defaultValue: "Request sent"), titleColor: SharedStyle.Colors.Text.sub)
                    } else {
                        KitActionRow(title: String(localized: "ContactInfo.action.sendRequest", defaultValue: "Send contact request"), systemImage: "person.badge.plus") {
                            Task { await viewModel.requestSubscription() }
                        }
                        .disabled(!viewModel.canWrite)
                    }
                    if viewModel.hasIncomingRequest {
                        allowMyStatusToggle
                    }
                }
                if viewModel.hasIncomingRequest {
                    KitActionRow(title: String(localized: .contactsSubscriptionReject), role: .destructive) {
                        Task { await viewModel.denySubscription() }
                    }
                    .disabled(!viewModel.canWrite)
                }
            }
        }
    }

    var seeTheirStatusToggle: some View {
        KitToggleRow(
            title: String(localized: "ContactInfo.sharing.seeTheirs", defaultValue: "See their status"),
            subtitle: viewModel.isAskingToSee ? String(localized: "ContactInfo.sharing.requestSent", defaultValue: "Request sent") : nil,
            isOn: Binding(
                get: { viewModel.seesTheirStatus },
                set: { on in
                    if on || viewModel.isAskingToSee {
                        Task { await viewModel.setSeesTheirStatus(on) }
                    } else {
                        showsStopSeeingAlert = true
                    }
                }
            )
        )
        .disabled(!viewModel.canWrite)
    }

    var allowMyStatusToggle: some View {
        KitToggleRow(
            title: String(localized: "ContactInfo.sharing.allowMine", defaultValue: "Allow them to see my status"),
            subtitle: viewModel.shareSubtitle,
            isOn: Binding(
                get: { viewModel.allowsMyStatus },
                set: { on in
                    if on {
                        Task { await viewModel.allowMyStatus() }
                    } else {
                        showsStopSharingAlert = true
                    }
                }
            )
        )
        .disabled(!viewModel.canWrite)
    }

    /// Remove contact, Block or Unblock, red (web's `#lastCard`)
    @ViewBuilder
    var lastSection: some View {
        let blocks = viewModel.blockingSupported && !viewModel.isSelf
        if viewModel.isInRoster || blocks {
            Section {
                if viewModel.isInRoster {
                    KitActionRow(title: String(localized: "ContactInfo.action.removeContact", defaultValue: "Remove contact…"), systemImage: "person.slash", role: .destructive) {
                        showsRemoveAlert = true
                    }
                    .disabled(!viewModel.canEditRoster || viewModel.isWorking)
                }
                if blocks {
                    if viewModel.isBlocked {
                        KitActionRow(title: BlockQuestion.unblock, systemImage: "hand.raised.slash") {
                            Task { await viewModel.unblock() }
                        }
                        .disabled(!viewModel.canWrite)
                    } else {
                        KitActionRow(title: BlockQuestion.action, systemImage: "hand.raised", role: .destructive) {
                            Task { await askBlock() }
                        }
                        .disabled(!viewModel.canWrite)
                    }
                }
            }
        }
    }

    var moreMenu: [KitMenuEntry] {
        var entries: [KitMenuEntry] = []
        if viewModel.canEditRoster {
            entries.append(.item(KitMenuItem(id: "rename", title: String(localized: "Edit name"), systemImage: "pencil") {
                nameDraft = viewModel.rosterName
                showsRename = true
            }))
        }
        if let address = URL(string: "xmpp:\(viewModel.peerJID.rawValue)") {
            entries.append(.item(KitMenuItem(id: "share", title: String(localized: "ContactInfo.action.share", defaultValue: "Share contact"), systemImage: "square.and.arrow.up") {
                sharing = AttachmentFileItem(url: address)
            }))
        }
        entries += ChatMuteMenu.entries(
            isMuted: viewModel.isMuted,
            roomLevel: nil,
            onMute: { choice in Task { await viewModel.mute(choice) } },
            onUnmute: { Task { await viewModel.unmute() } }
        )
        entries.append(refreshAvatarItem)
        entries.append(.separator("clear"))
        entries.append(.item(KitMenuItem(id: "clear", title: String(localized: "ContactInfo.action.clearHistory", defaultValue: "Clear history"), systemImage: "trash", role: .destructive) {
            showsClearAlert = true
        }))
        return entries
    }

    var refreshAvatarItem: KitMenuEntry {
        .item(KitMenuItem(id: "avatar", title: String(localized: "Contacts.Action.refreshAvatar", defaultValue: "Refresh avatar"), systemImage: "arrow.clockwise") {
            Task { await avatars.refresh(viewModel.peerJID, account: viewModel.owner) }
        })
    }

    func copyAddress() {
        UIPasteboard.general.string = viewModel.peerJID.rawValue
        router.showStatusToast(.normal(iconName: "document.on.document", title: String(localized: .contactInfoCopyJidConfirmation)))
    }

    func copy(_ value: String) {
        UIPasteboard.general.string = value
        router.showStatusToast(.normal(iconName: "document.on.document", title: String(localized: .chatCardCopied)))
    }

    /// the chat, on the window: out of the modal first where the page is in one
    func openChat() {
        let (owner, peer, name) = (viewModel.owner, viewModel.peerJID, viewModel.displayName)
        // opened over this very chat, the page only goes
        if let modal, let under = modal.chat, under.owner == owner, under.chatJID == peer.rawValue { return modal.close(from: router) }
        router.leaveModal(modal) { [env, chatPane] router in
            router.showChat(in: chatPane, owner: owner, peer: peer, replacing: modal?.chat?.peer == peer, .init(appEnv: env, owner: owner, peer: peer, displayName: name))
        }
    }

    /// one device starts at once, several are asked about; a chat that cannot start says why in libtacky's own word
    func askSecret() {
        startSecret { api, owner, peer in
            let resources = viewModel.isSelf ? [:] : try await api.presenceResources(owner, jid: peer).filter(\.value.isOnline)
            let devices = SecretChat.devices(resources, tagged: viewModel.chatRow?.raw["otr_tagged"].boolValue == true)
            if devices.isEmpty, !resources.isEmpty { throw SecretChatRefusal.unsupported }
            if devices.count > 1 {
                secretDevices = SecretDevices(list: devices)
                return nil
            }
            return try await api.otrStart(owner, jid: devices.first.map { "\(peer)/\($0.resource)" } ?? peer)
        }
    }

    /// the secret chat it answers opens as Open chat does
    func startSecret(_ start: @escaping @MainActor (TackyAPI, String, String) async throws -> String?) {
        guard !startsSecret else { return }
        startsSecret = true
        let (owner, peer, name) = (viewModel.owner, viewModel.peerJID, viewModel.displayName)
        Task {
            defer { startsSecret = false }
            do {
                guard let jid = try await start(env.api(), owner.rawValue, peer.rawValue) else { return }
                let entry = env.heldChatRow?(owner, jid) ?? .secret(jid: jid, name: name)
                router.leaveModal(modal) { [env, chatPane] router in
                    guard let chat = ChatViewModel(appEnv: env, owner: owner, privateChat: entry) else { return }
                    router.showChat(in: chatPane, replacing: modal?.chat?.peer == peer, chat)
                }
            } catch {
                router.showStatusToast(.warning(title: SecretWords.error(error)))
            }
        }
    }

    /// their keys: over the window beside the panel, or in place of this page's sheet on a phone
    func showEncryption() {
        router.showEncryption(.contact(owner: viewModel.owner, peer: viewModel.peerJID), env: env, from: modal, isWideWindow: isWideWindow)
    }

    /// rings at once where they can take a call, asks first where they appear offline, says why not otherwise
    func call() {
        switch viewModel.callReach {
        case .ready:
            startCall()

        case .offline:
            showsOfflineCall = true

        case .unreachable:
            router.showStatusToast(.warning(title: CallReach.cannotCall))
        }
    }

    var callHint: String {
        switch viewModel.callReach {
        case .ready: ""
        case .offline: CallReach.offlineHint(viewModel.displayName)
        case .unreachable: CallReach.cannotCall
        }
    }

    func askBlock() async {
        let target = await env.reportTarget(viewModel.peerJID, name: viewModel.displayName, account: viewModel.owner, messages: messages())
        blockQuestion = BlockQuestion(kind: .contact, name: viewModel.displayName, report: target) { [viewModel] in
            await viewModel.block()
        }
    }

    func startCall() {
        let (peer, owner) = (viewModel.peerJID, viewModel.owner)
        Task { await env.calls?.startCall(to: peer, account: owner) }
    }
}

/// The card's questions: rename, remove, clear the history, stop sharing, stop seeing, and an error.
private struct ContactInfoAlerts: ViewModifier {
    @ObservedObject var viewModel: ContactInfoViewModel
    @Binding var showsRemoveAlert: Bool
    @Binding var showsClearAlert: Bool
    @Binding var showsStopSharingAlert: Bool
    @Binding var showsStopSeeingAlert: Bool
    @Binding var showsRename: Bool
    @Binding var nameDraft: String
    let keepsHistory: Bool

    func body(content: Content) -> some View {
        content
            .alert(String(localized: .globalError), isPresented: Binding(get: { viewModel.errorMessage != nil }, set: { if !$0 { viewModel.errorMessage = nil } })) {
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
                    Task { await viewModel.saveRosterName() }
                }
            }
            .alert(String(localized: .contactInfoRemoveTitle), isPresented: $showsRemoveAlert) {
                Button(.globalCancel, role: .cancel) {}
                Button(String(localized: .contactInfoRemoveTitle), role: .destructive) {
                    Task { await viewModel.removeContact() }
                }
            }
            .alert(ClearHistory.question, isPresented: $showsClearAlert) {
                Button(.globalCancel, role: .cancel) {}
                Button(ClearHistory.confirm, role: .destructive) {
                    Task { await viewModel.clearHistory() }
                }
            } message: {
                Text(ClearHistory.message(keeps: keepsHistory))
            }
            .alert(String(localized: "ContactInfo.stopSharing.title", defaultValue: "Stop sharing your status?"), isPresented: $showsStopSharingAlert) {
                Button(.globalCancel, role: .cancel) {}
                Button(String(localized: "ContactInfo.stopSharing.confirm", defaultValue: "Stop sharing"), role: .destructive) {
                    Task { await viewModel.denySubscription() }
                }
            } message: {
                Text(String(localized: "ContactInfo.stopSharing.message", defaultValue: "They won’t see when you’re online or your status message"))
            }
            .alert(String(localized: "ContactInfo.stopSeeing.title", defaultValue: "Stop seeing their status?"), isPresented: $showsStopSeeingAlert) {
                Button(.globalCancel, role: .cancel) {}
                Button(String(localized: "ContactInfo.stopSeeing.confirm", defaultValue: "Stop seeing"), role: .destructive) {
                    Task { await viewModel.stopSeeing() }
                }
            }
    }
}

/// Encryption: the closed padlock while the chat is encrypted, the open one in the warning colour while not.
struct ContactEncryptionAction: View {
    @ObservedObject var model: OMEMODevicesModel
    let action: () -> Void

    var body: some View {
        let off = (model.chatState?.enabled ?? model.isEnabled) == false
        KitActionButton(
            systemImage: off ? "lock.open" : "lock",
            title: String(localized: "ContactInfo.tile.encryption", defaultValue: "Encryption"),
            tint: off ? SharedStyle.Colors.Status.orange : SharedStyle.Colors.Elements.active,
            action: action
        )
        .accessibilityIdentifier("contact.tile.encryption")
    }
}

/// Devices: a line per device they are online on (web's views/device-rows.ts), its glyph, its name with the
/// resource's own part dimmed after it, and when it was last used.
struct ContactDevicesRow: View {
    let devices: [ContactDevice]

    var body: some View {
        VStack(alignment: .leading, spacing: SharedStyle.Space.x6) {
            Text(String(localized: "ContactInfo.field.devices", defaultValue: "Devices"))
                .font(SharedStyle.Fonts.subheadline)
                .foregroundStyle(SharedStyle.Colors.Text.sub)
            ForEach(devices) { device in
                HStack(alignment: .firstTextBaseline, spacing: SharedStyle.Space.x8) {
                    Image(systemName: device.systemImage)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                        .frame(minWidth: SharedStyle.Fonts.element(SharedStyle.Space.x20))
                        .accessibilityHidden(true)
                    // the client's name cut at its end, the resource's own part on a line under it
                    VStack(alignment: .leading, spacing: 0) {
                        Text(device.name.isEmpty ? String(localized: "Omemo.devices.unnamed", defaultValue: "Unnamed device") : device.name)
                            .foregroundStyle(SharedStyle.Colors.Text.main)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        if let tag = device.tag {
                            Text(verbatim: tag)
                                .font(SharedStyle.Fonts.subheadline)
                                .foregroundStyle(SharedStyle.Colors.Text.sub)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                    .layoutPriority(1)
                    Spacer(minLength: SharedStyle.Space.x4)
                    if let seen = device.seenText() {
                        Text(seen)
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                            .lineLimit(1)
                    }
                }
                .font(SharedStyle.Fonts.body)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// An address as `xmpp:` in a QR code, to be scanned from another phone: the code on white, the address under it,
/// the sheet's bar with the cross. A group's code says `?join`.
struct ContactAddressQRSheet: View {
    @Environment(\.dismiss) private var dismiss

    let name: String
    let jid: String
    /// what the code says; `xmpp:` and the address when not given
    var uri: String?

    var body: some View {
        VStack(spacing: SharedStyle.Space.x16) {
            if let image = QRCodeImage.make(uri ?? "xmpp:\(jid)") {
                Image(uiImage: image)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                    .padding(SharedStyle.Space.x16)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: SharedStyle.Radius.medium, style: .continuous))
                    .frame(maxWidth: 260)
                    .accessibilityLabel(String(localized: "ContactInfo.qr.show", defaultValue: "Show QR code"))
                    .accessibilityValue(jid)
            }
            Text(jid)
                .font(SharedStyle.Fonts.body)
                .foregroundStyle(SharedStyle.Colors.Text.sub)
                .textSelection(.enabled)
                .multilineTextAlignment(.center)
        }
        .padding(SharedStyle.Space.x16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .kitSheetBar(name) { dismiss() }
        .presentationDetents([.medium, .large])
    }
}
