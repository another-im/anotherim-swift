import AnotherXMPPC
import SwiftfulRouting
import SwiftUI

struct OMEMOSecuritySheet: View {
    @Environment(\.router) private var router
    @StateObject private var viewModel: OMEMOSecurityViewModel

    init(appEnv: AppEnvironment, owner: BareJID, peerJID: BareJID) {
        _viewModel = StateObject(wrappedValue: OMEMOSecurityViewModel(
            appEnv: appEnv,
            owner: owner,
            peerJID: peerJID
        ))
    }

    var body: some View {
        List {
            statusSection
            policySection
            identitiesSection
            if !viewModel.ownIdentityBlockers.isEmpty {
                ownIdentitiesSection
            }
            actionsSection
        }
        .sharedTopBar(
            title: String(localized: .omemoSecurityTitle),
            leading: {
                SharedTopBarButton(
                    image: Image(systemName: "xmark"),
                    action: {
                        router.dismissScreen()
                    }
                )
            }
        )
        .task {
            await viewModel.activate()
        }
        .onDisappear {
            viewModel.stop()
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
    }

    private var statusSection: some View {
        Section(String(localized: .omemoSecurityStatusSection)) {
            LabeledContent(String(localized: .omemoSecurityStatusPeer), value: viewModel.peerJID.rawValue)
            LabeledContent(
                String(localized: .omemoSecurityStatusState),
                value: viewModel.dialog?.status.title ?? String(localized: .omemoSecurityStatusLoading)
            )

            if let snapshot = viewModel.dialog {
                LabeledContent(String(localized: .omemoSecurityStatusProtocol), value: snapshot.effectiveProtocol.title)
                LabeledContent(String(localized: .omemoSecurityStatusTrustedDevices), value: String(snapshot.trustedCount))
                LabeledContent(String(localized: .omemoSecurityStatusUnknownDevices), value: String(snapshot.unknownCount))
                LabeledContent(
                    String(localized: .omemoSecurityStatusDistrustedDevices),
                    value: String(snapshot.distrustedCount)
                )
                LabeledContent(
                    String(localized: .omemoSecurityStatusMissingBundles),
                    value: String(snapshot.missingBundleCount)
                )
            }
        }
    }

    private var policySection: some View {
        Section {
            if let policy = viewModel.dialog?.effectivePolicy {
                LabeledContent(String(localized: .omemoSecurityPolicyTitle), value: policy.title)

                if let reason = viewModel.dialog?.policyReason, !reason.isEmpty {
                    LabeledContent(String(localized: .omemoSecurityPolicyReason), value: reason)
                }

                if policy == .blocked {
                    Button(String(localized: .omemoSecurityPolicyConfirmPlaintext)) {
                        Task {
                            await viewModel.confirmPlaintext()
                        }
                    }
                    .disabled(viewModel.isWorking)
                } else if policy == .plaintext {
                    Button(String(localized: .omemoSecurityPolicyResumeEncrypted)) {
                        Task {
                            await viewModel.resumeEncrypted()
                        }
                    }
                    .disabled(viewModel.isWorking)
                }
            } else {
                LabeledContent(
                    String(localized: .omemoSecurityPolicyTitle),
                    value: String(localized: .omemoSecurityStatusLoading)
                )
            }
        } header: {
            Text(.omemoSecurityPolicySection)
        } footer: {
            Text(.omemoSecurityPolicyFooter)
        }
    }

    private var identitiesSection: some View {
        Section(String(localized: .omemoSecurityIdentitiesSection)) {
            if viewModel.identities.isEmpty {
                Text(.omemoSecurityIdentitiesEmpty)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
            } else {
                ForEach(viewModel.identities.groupedByDevice()) { group in
                    deviceGroupRow(group)
                }
            }
        }
    }

    private func deviceGroupRow(_ group: OMEMODeviceGroup) -> some View {
        SharedOMEMODeviceView(
            group: group,
            isWorking: viewModel.isWorking,
            onTrustChange: { trust, identities in
                Task {
                    await viewModel.setTrust(trust, for: identities)
                }
            }
        )
    }

    private var ownIdentitiesSection: some View {
        Section {
            ForEach(viewModel.ownIdentityBlockers.groupedByDevice()) { group in
                deviceGroupRow(group)
            }
        } header: {
            Text(.omemoSecurityIdentitiesOwnSection)
        } footer: {
            Text(.omemoSecurityIdentitiesOwnFooter)
        }
    }

    private var actionsSection: some View {
        Section {
            SharedListAttributedRow(
                leadingItem: {
                    Image(systemName: "arrow.clockwise")
                        .foregroundStyle(SharedStyle.Colors.Status.blue)
                        .font(SharedStyle.Fonts.head2semibold)
                },
                title: String(localized: .omemoSecurityActionsSynchronize),
                role: .normal,
                trailingItem: {
                    EmptyView()
                },
                action: {
                    Task {
                        await viewModel.synchronize()
                    }
                }
            )
            .disabled(viewModel.isWorking || viewModel.isSynchronizing)

            SharedListAttributedRow(
                leadingItem: {
                    Image(systemName: "arrow.down.left.arrow.up.right")
                        .foregroundStyle(SharedStyle.Colors.Status.red)
                        .font(SharedStyle.Fonts.head2semibold)
                },
                title: String(localized: .omemoSecurityActionsReset),
                role: .destructive,
                trailingItem: {
                    EmptyView()
                },
                action: {
                    Task {
                        await viewModel.resetSessions()
                    }
                }
            )
            .disabled(viewModel.isWorking)
        }
    }
}

@MainActor
final class OMEMOSecurityViewModel: ObservableObject {
    @Published private(set) var dialog: OMEMODialogSnapshot?
    @Published private(set) var identities: [OMEMOIdentitySnapshot] = []
    @Published private(set) var ownIdentityBlockers: [OMEMOIdentitySnapshot] = []
    @Published private(set) var isWorking = false
    @Published private(set) var isSynchronizing = false
    @Published var errorMessage: String?

    let peerJID: BareJID

    private let appEnv: AppEnvironment
    private let owner: BareJID
    private var eventsTask: Task<Void, Never>?

    init(appEnv: AppEnvironment, owner: BareJID, peerJID: BareJID) {
        self.appEnv = appEnv
        self.owner = owner
        self.peerJID = peerJID
    }

    deinit {
        eventsTask?.cancel()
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

    func synchronize() async {
        await perform { runtime, clientID in
            let operationID = try await runtime.syncOMEMO(for: self.peerJID, account: self.owner)
            _ = try await runtime.waitForCompletion(operationID, clientID: clientID)
        }
    }

    func confirmPlaintext() async {
        await perform { runtime, clientID in
            let operationID = try await runtime.confirmOMEMOPlaintext(
                for: self.peerJID,
                account: self.owner
            )
            _ = try await runtime.waitForCompletion(operationID, clientID: clientID)
        }
    }

    func resumeEncrypted() async {
        await perform { runtime, clientID in
            let operationID = try await runtime.resumeOMEMOEncrypted(
                for: self.peerJID,
                account: self.owner
            )
            _ = try await runtime.waitForCompletion(operationID, clientID: clientID)
        }
    }

    func setTrust(_ trust: OMEMOTrust, for identities: [OMEMOIdentitySnapshot]) async {
        guard !identities.isEmpty else { return }
        await perform { runtime, clientID in
            for identity in identities {
                let operationID = try await runtime.setOMEMOTrust(
                    trust,
                    identity: identity,
                    account: self.owner
                )
                _ = try await runtime.waitForCompletion(operationID, clientID: clientID)
            }
        }
    }

    func resetSessions() async {
        await perform { runtime, clientID in
            let operationID = try await runtime.resetOMEMOSessions(
                for: self.peerJID,
                account: self.owner
            )
            _ = try await runtime.waitForCompletion(operationID, clientID: clientID)
        }
    }
}

private extension OMEMOSecurityViewModel {
    func startEventsIfNeeded(runtime: XMPPRuntime) async {
        guard eventsTask == nil else { return }
        let events = await runtime.events()
        eventsTask = Task { [weak self] in
            for await event in events {
                guard !Task.isCancelled, let self else { return }
                guard event.account == self.owner else { continue }
                switch event.kind {
                case .omemoSyncStarted(let sync) where sync.jid == self.peerJID:
                    self.isSynchronizing = true

                case .omemoSyncFinished(let sync) where sync.jid == self.peerJID:
                    self.isSynchronizing = false

                case .omemoSyncFailed(let sync, _) where sync == nil || sync?.jid == self.peerJID:
                    self.isSynchronizing = false

                default:
                    break
                }
                if event.affectsOMEMOSecurity(peerJID: self.peerJID, owner: self.owner) {
                    await self.reload(runtime: runtime)
                }
            }
        }
    }

    func reload(runtime: XMPPRuntime) async {
        do {
            let snapshot = try await runtime.omemoDialogSnapshot(for: peerJID, account: owner)
            let identities = try await runtime.omemoIdentitySnapshots(for: peerJID, account: owner)
            let ownIdentities: [OMEMOIdentitySnapshot]
            if snapshot.trustBlockingOwnDeviceCount > 0 {
                ownIdentities = try await runtime.omemoIdentitySnapshots(for: owner, account: owner)
            } else {
                ownIdentities = []
            }

            dialog = snapshot
            self.identities = identities
            ownIdentityBlockers = ownIdentities.filter { identity in
                identity.protocol == snapshot.effectiveProtocol
                    && !identity.currentDevice
                    && identity.trust == .unknown
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func perform(_ operation: (XMPPRuntime, XMPPClientID) async throws -> Void) async {
        guard !isWorking else { return }
        isWorking = true
        defer { isWorking = false }

        do {
            let runtime = try appEnv.xmppRuntime()
            guard let clientID = await runtime.clientID(for: owner) else {
                throw XMPPError.from(code: AXC_STATUS_NOT_FOUND)
            }
            try await operation(runtime, clientID)
            await reload(runtime: runtime)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private extension XMPPEvent {
    func affectsOMEMOSecurity(peerJID: BareJID, owner: BareJID) -> Bool {
        switch kind {
        case .omemoDialogChanged(let snapshot):
            return snapshot.jid == peerJID || snapshot.jid == owner

        case .omemoDialogsInvalidated:
            return true

        case .omemoIdentitiesChanged(let jid, _):
            return jid == peerJID || jid == owner

        case .omemoIdentityChanged(let change):
            return change.identity.jid == peerJID || change.identity.jid == owner

        case .omemoSyncStarted(let sync), .omemoSyncFinished(let sync):
            return sync.jid == peerJID

        case .omemoSyncFailed(let sync, _):
            return sync?.jid == peerJID

        default:
            return false
        }
    }
}
