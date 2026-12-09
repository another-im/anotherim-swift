import SwiftfulRouting
import SwiftUI

/// Reads one account's sessions (`OwnSessions`) and ends another device's
/// access (`clients revoke`), for `SessionsScreen`: anotherim-js's
/// `readSessions` and `readThisDevice`.
@MainActor
final class SessionsModel: ObservableObject {
    enum Phase: Equatable {
        /// The account is not connected: nothing can be asked.
        case offline
        case loading
        case loaded(OwnSessionList)
    }

    @Published private(set) var phase = Phase.loading
    @Published var errorMessage: String?

    let account: BareJID
    private let runtime: XMPPRuntime?
    private var generation = 0

    init(runtime: XMPPRuntime?, account: BareJID) {
        self.runtime = runtime
        self.account = account
    }

    convenience init(appEnv: AppEnvironment, account: BareJID) {
        self.init(runtime: try? appEnv.xmppRuntime(), account: account)
    }

    /// Ask again: which session is this device, whether the server lists
    /// clients, and the list, else our online resources. The resources
    /// fail to nothing; a list that fails though offered falls back to them.
    func load() async {
        generation += 1
        let asked = generation
        guard let runtime, await runtime.state(for: account).permitsOnlineActions else {
            phase = .offline
            return
        }
        if case .loaded = phase {} else { phase = .loading }
        let acc = account.rawValue
        let api = runtime.api
        async let bound = try? api.connBoundJID(acc)
        async let userAgent = try? api.accountUserAgentID(acc)
        async let supported = try? api.clientsSupported(acc)
        async let presences = try? api.presenceResources(acc, jid: acc)
        let me = ThisDevice(boundJID: await bound ?? "", userAgentID: await userAgent ?? "")
        let resources = (await presences ?? [:])
            .filter { $0.value.isOnline }
            .map { OwnResource(resource: $0.key, presence: $0.value) }
        var clients: [TackyTypes.Client]?
        if await supported == true {
            clients = try? await api.clientsList(acc)
        }
        guard asked == generation else { return }
        phase = .loaded(OwnSessions.build(clients: clients, resources: resources, me: me))
    }

    /// Read again each time the account comes online, for as long as the
    /// page shows: one opened while connecting would otherwise say
    /// "Connect to see your sessions." until pulled.
    func reloadWhenReady() async {
        guard let runtime else { return }
        let account = account
        let readies = await runtime.events { $0.account == account && $0.kind == .connectionState(.ready) }
        for await _ in readies {
            await load()
        }
    }

    /// End the session's access, then read the list again.
    func revoke(_ session: OwnSession) async {
        guard session.canRevoke, let runtime else { return }
        do {
            try await runtime.api.clientsRevoke(account.rawValue, id: session.clientID)
        } catch {
            errorMessage = XMPPError.from(error).message
        }
        await load()
    }
}
