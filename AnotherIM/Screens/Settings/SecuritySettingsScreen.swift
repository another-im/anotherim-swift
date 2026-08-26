import SwiftfulRouting
import SwiftUI

struct SecuritySettingsScreen: View {
    @Environment(\.router) private var router
    @ObservedObject private var settingsViewModel: SettingsViewModel
    @StateObject private var viewModel: SecuritySettingsViewModel

    init(appEnv: AppEnvironment, settingsViewModel: SettingsViewModel) {
        self.settingsViewModel = settingsViewModel
        _viewModel = StateObject(wrappedValue: SecuritySettingsViewModel(appEnv: appEnv))
    }

    var body: some View {
        Form {
            ForEach(settingsViewModel.accounts) { account in
                accountSection(account)
            }
        }
        .background(Color.Material.Background.light)
        .sharedTopBar(
            title: L10n.Settings.General.security,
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
        .task(id: settingsViewModel.accounts) {
            await viewModel.reload(settingsViewModel.accounts)
        }
        .alert(
            L10n.Global.error,
            isPresented: Binding(
                get: { viewModel.errorMessage != nil },
                set: { if !$0 { viewModel.errorMessage = nil } }
            )
        ) {
            Button(L10n.Global.ok, role: .cancel) {}
        } message: {
            Text(viewModel.errorMessage ?? "")
        }
    }
}

private extension SecuritySettingsScreen {
    func accountSection(_ account: SettingsAccountState) -> some View {
        Section {
            if !settingsViewModel.isEnabled(account) {
                Text(L10n.Security.Devices.accountDisabled)
                    .foregroundStyle(Color.Material.Text.sub)
            } else if viewModel.identities[account.id, default: []].isEmpty {
                Text(L10n.Security.Devices.empty)
                    .foregroundStyle(Color.Material.Text.sub)
            } else {
                ForEach(viewModel.identities[account.id, default: []].groupedByDevice()) { group in
                    deviceGroupRow(group, owner: account.id)
                }
            }

            Button(L10n.Security.Devices.synchronize) {
                Task {
                    await viewModel.synchronize(account.id)
                }
            }
            .disabled(
                !account.connection.permitsOnlineActions
                    || viewModel.workingAccounts.contains(account.id)
            )
        } header: {
            Text(account.id.rawValue)
        } footer: {
            Text(L10n.Security.Devices.footer)
        }
    }

    func deviceGroupRow(_ group: OMEMODeviceGroup, owner: BareJID) -> some View {
        SharedOMEMODeviceView(
            group: group,
            isWorking: viewModel.workingAccounts.contains(owner),
            onTrustChange: { trust, identities in
                Task {
                    await viewModel.setTrust(trust, identities: identities, owner: owner)
                }
            }
        )
    }
}

@MainActor
final class SecuritySettingsViewModel: ObservableObject {
    @Published private(set) var identities: [BareJID: [OMEMOIdentitySnapshot]] = [:]
    @Published private(set) var workingAccounts: Set<BareJID> = []
    @Published var errorMessage: String?

    private let appEnv: AppEnvironment

    init(appEnv: AppEnvironment) {
        self.appEnv = appEnv
    }

    func reload(_ accounts: [SettingsAccountState]) async {
        guard let runtime = try? appEnv.xmppRuntime() else { return }
        var values: [BareJID: [OMEMOIdentitySnapshot]] = [:]

        for account in accounts where account.record.enabled {
            values[account.id] = await loadIdentities(account.id, runtime: runtime)
        }

        identities = values
    }

    func synchronize(_ owner: BareJID) async {
        await perform(owner) { runtime, clientID in
            let operationID = try await runtime.syncOMEMO(for: owner, account: owner)
            _ = try await runtime.waitForCompletion(operationID, clientID: clientID)
        }
    }

    func setTrust(
        _ trust: OMEMOTrust,
        identities: [OMEMOIdentitySnapshot],
        owner: BareJID
    ) async {
        await perform(owner) { runtime, clientID in
            for identity in identities {
                let operationID = try await runtime.setOMEMOTrust(
                    trust,
                    identity: identity,
                    account: owner
                )
                _ = try await runtime.waitForCompletion(operationID, clientID: clientID)
            }
        }
    }
}

private extension SecuritySettingsViewModel {
    func perform(
        _ owner: BareJID,
        operation: (XMPPRuntime, XMPPClientID) async throws -> Void
    ) async {
        guard !workingAccounts.contains(owner) else { return }
        workingAccounts.insert(owner)
        defer { workingAccounts.remove(owner) }

        do {
            let runtime = try appEnv.xmppRuntime()
            guard let clientID = await runtime.clientID(for: owner) else {
                throw AccountManagementError.unavailable(owner)
            }
            try await operation(runtime, clientID)
            identities[owner] = await loadIdentities(owner, runtime: runtime)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func loadIdentities(_ owner: BareJID, runtime: XMPPRuntime) async -> [OMEMOIdentitySnapshot] {
        let values = (try? await runtime.omemoIdentitySnapshots(for: owner, account: owner)) ?? []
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
