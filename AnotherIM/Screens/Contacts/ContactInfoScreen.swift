import AnotherXMPPC
import SwiftfulRouting
import SwiftUI
import UIKit

struct ContactInfoScreen: View {
    @Environment(\.router) private var router
    @EnvironmentObject private var env: AppEnvironment
    @EnvironmentObject private var avatars: AvatarService
    @StateObject private var viewModel: ContactInfoViewModel
    @State private var showsRemoveAlert = false

    init(viewModel: ContactInfoViewModel) {
        _viewModel = StateObject(wrappedValue: viewModel)
    }

    var body: some View {
        Form {
            profileSection
            // if viewModel.rosterItem != nil {
            //     nicknameSection
            // }
            // presenceSection
            statusSection
            resourcesSection
            attachmentsSection
            encryptionSection
            if viewModel.rosterItem != nil {
                removeSection
            }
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
        .alert(String(localized: .contactInfoTitle), isPresented: $showsRemoveAlert) {
            Button(.globalCancel, role: .cancel) {}
            Button(String(localized: .contactInfoRemoveTitle), role: .destructive) {
                Task {
                    await viewModel.removeContact()
                }
            }
        } message: {
            Text(.contactInfoRemoveMessage)
        }
    }
}

private extension ContactInfoScreen {
    var profileSection: some View {
        Section {
            VStack(spacing: SharedStyle.Spacing.default) {
                SharedAvatarView(
                    iconType: avatars.iconType(for: viewModel.peerJID, account: viewModel.owner),
                    iconSize: .large
                )

                Text(viewModel.displayName)
                    .font(SharedStyle.Fonts.head2semibold)
                    .foregroundStyle(SharedStyle.Colors.Text.main)

                Button {
                    UIPasteboard.general.string = viewModel.peerJID.rawValue
                    router.showStatusToast(.normal(
                        iconName: "document.on.document",
                        title: String(localized: .contactInfoCopyJidConfirmation)
                    ))
                } label: {
                    HStack(spacing: SharedStyle.Spacing.small) {
                        Text(viewModel.peerJID.rawValue)
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                        Image(systemName: "document.on.document")
                            .foregroundStyle(SharedStyle.Colors.Elements.active)
                    }
                    .font(SharedStyle.Fonts.body3)
                }

                if let calls = env.calls {
                    callActions(calls)
                }
            }
            .frame(maxWidth: .infinity)
        }
        .listRowBackground(Color.clear)
    }

    // var nicknameSection: some View {
    //     Section(String(localized:).Settings.Profile.nickname) {
    //         SharedNicknameEditor(
    //             title: String(localized:).Settings.Profile.nickname,
    //             text: $viewModel.rosterName,
    //             isEnabled: viewModel.canEditRoster,
    //             canSave: viewModel.canSaveRosterName,
    //             isWorking: viewModel.isWorking,
    //             action: {
    //                 Task {
    //                     await viewModel.saveRosterName()
    //                 }
    //             }
    //         )
    //     }
    // }
    //
    // var presenceSection: some View {
    //     Section(Strings.Presence.section) {
    //         LabeledContent(
    //             Strings.Presence.status,
    //             value: viewModel.presenceTitle
    //         )
    //
    //         if let status = viewModel.presence?.status, !status.isEmpty {
    //             LabeledContent(Strings.Presence.message, value: status)
    //         }
    //     }
    // }

    var statusSection: some View {
        Section {
            LabeledContent(
                String(localized: "ContactInfo.account"),
                value: viewModel.owner.rawValue
            )

            SharedNicknameEditor(
                title: String(localized: .settingsProfileNickname),
                text: $viewModel.rosterName,
                isEnabled: viewModel.canEditRoster,
                canSave: viewModel.canSaveRosterName,
                isWorking: viewModel.isWorking,
                action: {
                    Task {
                        await viewModel.saveRosterName()
                    }
                }
            )

            LabeledContent(
                String(localized: .contactInfoPresenceStatus),
                value: viewModel.presenceTitle
            )

            if let status = viewModel.presence?.status, !status.isEmpty {
                LabeledContent(String(localized: .contactInfoPresenceMessage), value: status)
            }
        }
    }

    var resourcesSection: some View {
        Section(String(localized: .contactInfoResourcesSection)) {
            if viewModel.resources.isEmpty {
                Text(.contactInfoResourcesEmpty)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
            } else {
                ForEach(viewModel.resources) { resource in
                    VStack(alignment: .leading, spacing: SharedStyle.Spacing.small) {
                        Text(resource.resource)
                            .font(SharedStyle.Fonts.body2)
                        HStack {
                            Text(viewModel.presenceTitle(resource.show))
                            Spacer()
                            Text("\(String(localized: .contactInfoResourcesPriority)) : \(resource.priority)")
                        }
                        .font(SharedStyle.Fonts.body3)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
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
                SharedListAttributedRow(
                    iconName: viewModel.isOMEMOReady
                        ? "lock.fill"
                        : "lock.open",
                    title: String(localized: .omemoSecurityTitle),
                    actionIconType: .app,
                    action: showEncryptionDetails
                )

                if let snapshot = viewModel.omemoDialog {
                    LabeledContent(
                        String(localized: .omemoSecurityStatusState),
                        value: snapshot.status.title
                    )
                }
            }
        }
    }

    func showEncryptionDetails() {
        router.showScreen(.fullScreenCover) { _ in
            OMEMOSecuritySheet(
                appEnv: env,
                owner: viewModel.owner,
                peerJID: viewModel.peerJID
            )
        }
    }

    var removeSection: some View {
        Section {
            Button(.contactInfoRemoveTitle, role: .destructive) {
                showsRemoveAlert = true
            }
            .disabled(!viewModel.canEditRoster || viewModel.isWorking)
        }
    }

    func callActions(_ calls: CallsModel) -> some View {
        HStack(spacing: SharedStyle.Spacing.default) {
            SharedTopBarButton(
                image: Image(systemName: "phone.fill"),
                isEnabled: viewModel.canCall && !calls.hasLiveCall
            ) {
                calls.startOutgoing(
                    owner: viewModel.owner,
                    peer: viewModel.peerJID,
                    name: viewModel.displayName,
                    media: .audio
                )
            }

            SharedTopBarButton(
                image: Image(systemName: "video.fill"),
                isEnabled: viewModel.canCall && !calls.hasLiveCall
            ) {
                calls.startOutgoing(
                    owner: viewModel.owner,
                    peer: viewModel.peerJID,
                    name: viewModel.displayName,
                    media: .video
                )
            }
        }
    }
}

@MainActor
final class ContactInfoViewModel: ObservableObject {
    @Published private(set) var rosterItem: RosterContactSnapshot?
    @Published private(set) var vCard: VCardSnapshot?
    @Published private(set) var nickName: String?
    @Published private(set) var presence: PresenceContactSnapshot?
    @Published private(set) var omemoDialog: OMEMODialogSnapshot?
    @Published private(set) var isBlocked = false
    @Published private(set) var connection: XMPPConnectionState = .stopped
    @Published var rosterName = ""
    @Published private(set) var isWorking = false
    @Published private(set) var didRemoveContact = false
    @Published var errorMessage: String?

    let owner: BareJID
    let peerJID: BareJID

    private let appEnv: AppEnvironment
    private var savedRosterName = ""
    private var eventsTask: Task<Void, Never>?
    private var loadGeneration: UInt64 = 0
    private var nickRefreshRequested = false

    init(
        appEnv: AppEnvironment,
        owner: BareJID,
        peerJID: BareJID,
        initialItem: RosterContactSnapshot? = nil
    ) {
        self.appEnv = appEnv
        self.owner = owner
        self.peerJID = peerJID
        rosterItem = initialItem
        rosterName = initialItem?.name ?? ""
        savedRosterName = initialItem?.name ?? ""
    }

    deinit {
        eventsTask?.cancel()
    }

    var displayName: String {
        normalized(rosterItem?.name)
            ?? normalized(nickName)
            ?? normalized(vCard?.fullName)
            ?? normalized(vCard?.nickname)
            ?? peerJID.localpart
            ?? peerJID.rawValue
    }

    var canEditRoster: Bool {
        rosterItem != nil && connection.permitsOnlineActions
    }

    var supportsOMEMO: Bool {
        peerJID.localpart != nil
    }

    var isOMEMOReady: Bool {
        switch omemoDialog?.status {
        case .readyOMEMO1, .readyOMEMO2:
            return true

        default:
            return false
        }
    }

    var canSaveRosterName: Bool {
        canEditRoster && normalized(rosterName) != normalized(savedRosterName)
    }

    var canCall: Bool {
        peerJID != owner
            && peerJID.localpart != nil
            && connection.permitsOnlineActions
            && !isBlocked
    }

    var resources: [PresenceResourceSnapshot] {
        presence?.resources.sorted { lhs, rhs in
            if lhs.priority != rhs.priority {
                return lhs.priority > rhs.priority
            }
            return lhs.resource.localizedCaseInsensitiveCompare(rhs.resource) == .orderedAscending
        } ?? []
    }

    var presenceTitle: String {
        guard let presence, presence.isAvailable else {
            return String(localized: .contactsPresenceOnline)
        }
        return presenceTitle(presence.show)
    }

    func presenceTitle(_ show: PresenceShow) -> String {
        switch show {
        case .available:
            return String(localized: .contactsPresenceOnline)

        case .chat:
            return String(localized: .contactInfoPresenceChat)

        case .away:
            return String(localized: .contactInfoPresenceAway)

        case .extendedAway:
            return String(localized: .contactInfoPresenceExtendedAway)

        case .doNotDisturb:
            return String(localized: .contactInfoPresenceDoNotDisturb)
        }
    }

    func activate() async {
        do {
            let runtime = try appEnv.xmppRuntime()
            await startEventsIfNeeded(runtime: runtime)
            await reload(runtime: runtime)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func stop() {
        eventsTask?.cancel()
        eventsTask = nil
    }

    func saveRosterName() async {
        guard let rosterItem else { return }
        let value = normalized(rosterName) ?? ""
        let succeeded = await perform { runtime, clientID in
            let operationID = try await runtime.setRosterItem(
                self.peerJID,
                name: self.normalized(value),
                groups: rosterItem.groups,
                account: self.owner
            )
            _ = try await runtime.waitForCompletion(operationID, clientID: clientID)
        }
        if succeeded {
            rosterName = value
            savedRosterName = value
            await reloadRoster()
        }
    }

    func removeContact() async {
        guard rosterItem != nil else { return }
        let succeeded = await perform { runtime, clientID in
            let operationID = try await runtime.removeRosterItem(
                self.peerJID,
                account: self.owner
            )
            _ = try await runtime.waitForCompletion(operationID, clientID: clientID)
        }
        if succeeded {
            didRemoveContact = true
        }
    }
}

private extension ContactInfoViewModel {
    func startEventsIfNeeded(runtime: XMPPRuntime) async {
        guard eventsTask == nil else { return }
        let events = await runtime.events()
        eventsTask = Task { [weak self] in
            for await event in events {
                guard !Task.isCancelled else { return }
                await self?.handle(event, runtime: runtime)
            }
        }
    }

    func reload(runtime: XMPPRuntime) async {
        loadGeneration &+= 1
        let generation = loadGeneration
        connection = await runtime.state(for: owner)

        let roster = try? await runtime.rosterSnapshot(for: owner)
        let nick = try? await runtime.nickSnapshot(for: peerJID, account: owner)
        let vCard = try? await runtime.vCardSnapshot(for: peerJID, account: owner)
        let presence = try? await runtime.presenceSnapshot(for: owner)
        let omemoDialog = try? await runtime.omemoDialogSnapshot(for: peerJID, account: owner)
        let blocking = try? await runtime.blockingSnapshot(for: owner)

        guard generation == loadGeneration else { return }
        applyRoster(roster)
        nickName = nick?.value
        self.vCard = vCard
        syncRosterNameIfPristine()
        self.presence = presence?.contacts.first(where: { $0.jid == peerJID })
        self.omemoDialog = omemoDialog
        isBlocked = blocking?.jids.contains(peerJID.rawValue) == true

        if connection.permitsOnlineActions {
            await refreshNickIfNeeded(runtime: runtime)
            _ = try? await runtime.fetchVCard(peerJID, account: owner)
        }
    }

    func reloadRoster() async {
        guard let runtime = try? appEnv.xmppRuntime() else { return }
        let roster = try? await runtime.rosterSnapshot(for: owner)
        applyRoster(roster)
    }

    func handle(_ event: XMPPEvent, runtime: XMPPRuntime) async {
        guard event.account == owner else { return }

        if event.kind.affectsConnectionState {
            connection = await runtime.state(for: owner)
            if connection.permitsOnlineActions {
                await refreshNickIfNeeded(runtime: runtime)
            }
        }

        switch event.kind {
        case .rosterChanged(let snapshot):
            applyRoster(snapshot)

        case .presenceChanged(let snapshot):
            presence = snapshot.contacts.first(where: { $0.jid == peerJID })

        case .nickChanged(let snapshot) where snapshot.jid == peerJID:
            nickName = snapshot.value
            syncRosterNameIfPristine()

        case .vCardChanged(let jid, let snapshot) where jid == peerJID:
            vCard = snapshot
            syncRosterNameIfPristine()

        case .omemoDialogChanged(let snapshot) where snapshot.jid == peerJID:
            omemoDialog = snapshot

        case .omemoDialogsInvalidated:
            omemoDialog = try? await runtime.omemoDialogSnapshot(for: peerJID, account: owner)

        case .blockingChanged:
            isBlocked = (try? await runtime.blockingSnapshot(for: owner))?.jids.contains(
                peerJID.rawValue
            ) == true

        default:
            break
        }
    }

    func refreshNickIfNeeded(runtime: XMPPRuntime) async {
        guard !nickRefreshRequested else { return }
        if (try? await runtime.fetchNick(peerJID, account: owner)) != nil {
            nickRefreshRequested = true
        }
    }

    func applyRoster(_ snapshot: RosterSnapshot?) {
        guard let snapshot else { return }
        let wasPristine = normalized(rosterName) == normalized(savedRosterName)
        rosterItem = snapshot.items.first(where: { $0.jid == peerJID })
        guard wasPristine else { return }
        syncRosterName()
    }

    func syncRosterNameIfPristine() {
        guard normalized(rosterName) == normalized(savedRosterName) else { return }
        syncRosterName()
    }

    func syncRosterName() {
        let value = normalized(rosterItem?.name)
            ?? normalized(nickName)
            ?? normalized(vCard?.fullName)
            ?? normalized(vCard?.nickname)
            ?? ""
        rosterName = value
        savedRosterName = value
    }

    func perform(operation: (XMPPRuntime, XMPPClientID) async throws -> Void) async -> Bool {
        guard !isWorking, connection.permitsOnlineActions else { return false }
        isWorking = true
        defer { isWorking = false }

        do {
            let runtime = try appEnv.xmppRuntime()
            guard let clientID = await runtime.clientID(for: owner) else {
                throw XMPPError.from(code: AXC_STATUS_NOT_FOUND)
            }
            try await operation(runtime, clientID)
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func normalized(_ value: String?) -> String? {
        guard let value else { return nil }
        let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return normalized.isEmpty ? nil : normalized
    }
}
