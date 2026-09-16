import SwiftfulRouting
import SwiftUI

struct SecuritySettingsScreen: View {
    @Environment(\.router) private var router
    @StateObject private var viewModel: SecuritySettingsViewModel

    init(appEnv: AppEnvironment, account: AccountRecord) {
        _viewModel = StateObject(wrappedValue: SecuritySettingsViewModel(appEnv: appEnv, account: account))
    }

    var body: some View {
        Form {
            Section {
                if !viewModel.account.enabled {
                    Text(.securityDevicesAccountDisabled)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                } else if viewModel.identities.isEmpty {
                    Text(.securityDevicesEmpty)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                } else {
                    ForEach(viewModel.identities.groupedByDevice()) { group in
                        SharedOMEMODeviceView(
                            group: group,
                            isWorking: viewModel.isWorking,
                            onTrustChange: { trust, identities in
                                Task {
                                    await viewModel.setTrust(trust, identities: identities)
                                }
                            }
                        )
                    }
                }

                SharedListAttributedRow(
                    leadingItem: {
                        Image(systemName: "arrow.clockwise")
                            .foregroundStyle(SharedStyle.Colors.Status.blue)
                            .font(SharedStyle.Fonts.head2semibold)
                    },
                    title: String(localized: .securityDevicesSynchronize),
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
                .disabled(!viewModel.canSynchronize || viewModel.isWorking)

            } header: {
                Text(viewModel.account.bareJID.rawValue)
            } footer: {
                Text(.securityDevicesFooter)
            }
        }
        .background(SharedStyle.Colors.Background.light)
        .sharedTopBar(
            title: String(localized: .settingsGeneralSecurity),
            subtitle: nil,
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
}

@MainActor
final class SecuritySettingsViewModel: ObservableObject {
    @Published private(set) var identities: [OMEMOIdentitySnapshot] = []
    @Published private(set) var connection: XMPPConnectionState = .stopped
    @Published private(set) var isWorking = false
    @Published var errorMessage: String?

    let account: AccountRecord

    private let appEnv: AppEnvironment
    private var eventsTask: Task<Void, Never>?

    init(appEnv: AppEnvironment, account: AccountRecord) {
        self.appEnv = appEnv
        self.account = account
    }

    deinit {
        eventsTask?.cancel()
    }

    var canSynchronize: Bool {
        account.enabled && connection.permitsOnlineActions
    }

    func activate() async {
        guard account.enabled else { return }
        do {
            let runtime = try appEnv.xmppRuntime()
            connection = await runtime.state(for: account.bareJID)
            identities = await loadIdentities(runtime)
            await startEventsIfNeeded(runtime)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func synchronize() async {
        await perform { runtime, clientID in
            let operationID = try await runtime.syncOMEMO(for: self.account.bareJID, account: self.account.bareJID)
            _ = try await runtime.waitForCompletion(operationID, clientID: clientID)
        }
    }

    func setTrust(_ trust: OMEMOTrust, identities: [OMEMOIdentitySnapshot]) async {
        await perform { runtime, clientID in
            for identity in identities {
                let operationID = try await runtime.setOMEMOTrust(
                    trust,
                    identity: identity,
                    account: self.account.bareJID
                )
                _ = try await runtime.waitForCompletion(operationID, clientID: clientID)
            }
        }
    }
}

private extension SecuritySettingsViewModel {
    func startEventsIfNeeded(_ runtime: XMPPRuntime) async {
        guard eventsTask == nil else { return }
        let events = await runtime.events()
        eventsTask = Task { [weak self] in
            for await event in events {
                guard !Task.isCancelled, let self else { return }
                guard event.account == self.account.bareJID else { continue }
                if event.kind.affectsConnectionState {
                    self.connection = await runtime.state(for: self.account.bareJID)
                }
                switch event.kind {
                case .omemoIdentitiesChanged:
                    self.identities = await self.loadIdentities(runtime)

                default:
                    break
                }
            }
        }
    }

    func perform(_ operation: (XMPPRuntime, XMPPClientID) async throws -> Void) async {
        guard !isWorking, canSynchronize else { return }
        isWorking = true
        defer { isWorking = false }

        do {
            let runtime = try appEnv.xmppRuntime()
            guard let clientID = await runtime.clientID(for: account.bareJID) else {
                throw AccountManagementError.unavailable(account.bareJID)
            }
            try await operation(runtime, clientID)
            identities = await loadIdentities(runtime)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func loadIdentities(_ runtime: XMPPRuntime) async -> [OMEMOIdentitySnapshot] {
        let values = (try? await runtime.omemoIdentitySnapshots(for: account.bareJID, account: account.bareJID)) ?? []
        return values.sorted {
            if $0.currentDevice != $1.currentDevice {
                return $0.currentDevice
            }
            if $0.protocol.sortOrder != $1.protocol.sortOrder {
                return $0.protocol.sortOrder > $1.protocol.sortOrder
            }
            return $0.deviceID < $1.deviceID
        }
    }
}
