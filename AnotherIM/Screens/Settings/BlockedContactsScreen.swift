import SwiftfulRouting
import SwiftUI

struct BlockedContactsScreen: View {
    @Environment(\.router) private var router
    @StateObject private var viewModel: BlockedContactsViewModel

    init(appEnv: AppEnvironment, account: BareJID) {
        _viewModel = StateObject(wrappedValue: BlockedContactsViewModel(
            appEnv: appEnv,
            account: account
        ))
    }

    var body: some View {
        Form {
            blockingSection
        }
        .background(Color.Material.Background.light)
        .sharedTopBar(
            title: L10n.Settings.Account.Blocking.header,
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
        .onDisappear {
            viewModel.stop()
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

private extension BlockedContactsScreen {
    var blockingSection: some View {
        Section {
            if let snapshot = viewModel.blocking {
                switch snapshot.support {
                case .unsupported:
                    Text(L10n.Settings.Account.Blocking.unsupported)
                        .foregroundStyle(Color.Material.Text.sub)

                case .unknown:
                    loading(snapshot)

                case .supported:
                    if snapshot.ready {
                        blockedContacts(snapshot.jids)
                    } else {
                        loading(snapshot)
                    }
                }
            } else {
                Text(L10n.Settings.Account.Blocking.unavailable)
                    .foregroundStyle(Color.Material.Text.sub)
            }

            Button(L10n.Settings.Account.Blocking.refresh) {
                Task {
                    await viewModel.refresh()
                }
            }
            .disabled(!viewModel.canUseServerControls || viewModel.isWorking)
        }
    }

    @ViewBuilder
    func blockedContacts(_ jids: [String]) -> some View {
        if jids.isEmpty {
            Text(L10n.Settings.Account.Blocking.empty)
                .foregroundStyle(Color.Material.Text.sub)
        } else {
            ForEach(jids, id: \.self) { jid in
                HStack {
                    Text(jid)
                    Spacer()
                    Button(L10n.Settings.Account.Blocking.unblock) {
                        Task {
                            await viewModel.unblock(jid)
                        }
                    }
                    .disabled(!viewModel.canUseServerControls || viewModel.isWorking)
                }
            }

            Button(L10n.Settings.Account.Blocking.unblockAll, role: .destructive) {
                Task {
                    await viewModel.unblockAll()
                }
            }
            .disabled(!viewModel.canUseServerControls || viewModel.isWorking)
        }
    }

    @ViewBuilder
    func loading(_ snapshot: BlockingSnapshot) -> some View {
        if let error = snapshot.error, !snapshot.pending {
            Text(error.localizedDescription)
                .foregroundStyle(Color.Material.Text.sub)
        } else {
            ProgressView(L10n.Settings.Account.Blocking.loading)
        }
    }
}

@MainActor
final class BlockedContactsViewModel: ObservableObject {
    @Published private(set) var blocking: BlockingSnapshot?
    @Published private(set) var connection: XMPPConnectionState = .stopped
    @Published private(set) var isWorking = false
    @Published var errorMessage: String?

    private let appEnv: AppEnvironment
    private let account: BareJID
    private var eventsTask: Task<Void, Never>?
    private var clientAvailable = false

    init(appEnv: AppEnvironment, account: BareJID) {
        self.appEnv = appEnv
        self.account = account
    }

    deinit {
        eventsTask?.cancel()
    }

    var canUseServerControls: Bool {
        clientAvailable
            && connection.permitsOnlineActions
            && blocking?.pending != true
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

    func refresh() async {
        await perform { runtime, clientID in
            let operationID = try await runtime.refreshBlocking(account: self.account)
            _ = try await runtime.waitForCompletion(operationID, clientID: clientID)
        }
    }

    func unblock(_ jid: String) async {
        await perform { runtime, clientID in
            let operationID = try await runtime.unblock([jid], account: self.account)
            _ = try await runtime.waitForCompletion(operationID, clientID: clientID)
        }
    }

    func unblockAll() async {
        await perform { runtime, clientID in
            let operationID = try await runtime.unblockAll(account: self.account)
            _ = try await runtime.waitForCompletion(operationID, clientID: clientID)
        }
    }
}

private extension BlockedContactsViewModel {
    func startEventsIfNeeded(runtime: XMPPRuntime) async {
        guard eventsTask == nil else { return }
        let events = await runtime.events()
        eventsTask = Task { [weak self] in
            for await event in events {
                guard !Task.isCancelled, let self else { return }
                guard event.account == self.account else { continue }

                if event.kind.affectsConnectionState {
                    await self.reload(runtime: runtime)
                    continue
                }

                if case .blockingChanged = event.kind {
                    await self.reload(runtime: runtime)
                }
            }
        }
    }

    func reload(runtime: XMPPRuntime) async {
        connection = await runtime.state(for: account)
        clientAvailable = await runtime.clientID(for: account) != nil
        guard clientAvailable else {
            blocking = nil
            return
        }

        do {
            blocking = try await runtime.blockingSnapshot(for: account)
        } catch {
            blocking = nil
            errorMessage = error.localizedDescription
        }
    }

    func perform(
        operation: (XMPPRuntime, XMPPClientID) async throws -> Void
    ) async {
        guard !isWorking, canUseServerControls else { return }
        isWorking = true
        defer { isWorking = false }

        do {
            let runtime = try appEnv.xmppRuntime()
            guard let clientID = await runtime.clientID(for: account) else {
                throw AccountManagementError.unavailable(account)
            }
            try await operation(runtime, clientID)
            await reload(runtime: runtime)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
