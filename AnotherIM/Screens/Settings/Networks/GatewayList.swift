import Foundation

/// A gateway to another network (XEP-0100) that an account's server lists.
struct GatewayEntry: Identifiable, Equatable, Sendable {
    let account: BareJID
    let jid: String
    let name: String
    /// Its disco identity's type: `telegram`, `matrix`, `sip`…
    let kind: String
    /// Linked by registering with it (XEP-0077, XEP-0100 4.1).
    let registers: Bool
    /// Turns what the user types into a JID to chat with (jabber:iq:gateway).
    let translates: Bool
    /// Offers ad-hoc commands (XEP-0050).
    let commands: Bool
    /// What its registration says; nil until asked, or for one that does not register.
    var registered: Bool?

    var id: String { "\(account.rawValue)\n\(jid)" }
    var network: ChatNetwork { ChatNetwork(gatewayType: kind) }

    var title: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? network.name : trimmed
    }

    var isLinked: Bool { registered == true }
    /// linked, or open to the server's accounts as it is
    var isConnected: Bool { isLinked || !registers }

    init?(account: BareJID, service: TackyService) {
        let identity = service.identities.first { $0.category == "gateway" }
        guard identity != nil || service.category == "gateway", !service.jid.isEmpty else { return nil }
        self.account = account
        jid = service.jid.lowercased()
        name = identity.map { $0.name.isEmpty ? service.name : $0.name } ?? service.name
        kind = identity?.type ?? service.type
        registers = service.features.contains("jabber:iq:register")
        translates = service.features.contains("jabber:iq:gateway")
        commands = service.features.contains("http://jabber.org/protocol/commands")
    }
}

/// The gateways each account's server lists (`search services`), and
/// whether the account is linked to each (`gateway registration`, its
/// <registered/>, XEP-0100 4.2). Shared by the Networks pages and Add
/// contact.
@MainActor
final class GatewayList: ObservableObject {
    static let shared = GatewayList()

    @Published private(set) var byAccount: [BareJID: [GatewayEntry]] = [:]
    @Published private(set) var failed: Set<BareJID> = []

    /// Gateways with a Link sheet open: a registration get starts a
    /// gateway's login over (tackygram cancels the one under way), so none
    /// is sent to them until the sheet closes.
    private var linking: Set<String> = []

    func gateways(of account: BareJID) -> [GatewayEntry] {
        byAccount[account] ?? []
    }

    func isLoaded(_ account: BareJID) -> Bool {
        byAccount[account] != nil
    }

    /// The linked gateways that can name one of their users from what is typed.
    func translators(of account: BareJID) -> [GatewayEntry] {
        gateways(of: account).filter { $0.translates && $0.isConnected }
    }

    /// the gateways of the account and how it stands with each, asked for what is not known yet
    func learn(_ account: BareJID, api: TackyAPI) async {
        if !isLoaded(account) {
            await load(account, api: api)
        }
        for entry in gateways(of: account) where entry.registers && entry.registered == nil {
            await readRegistration(entry, api: api)
        }
    }

    func load(_ account: BareJID, api: TackyAPI) async {
        do {
            let services = try await api.searchServices(account.rawValue)
            failed.remove(account)
            apply(account, services: services, api: api)
        } catch {
            if byAccount[account] == nil {
                failed.insert(account)
            }
        }
    }

    /// The services as listed; what was known of a gateway already stays,
    /// and each new one that registers is asked how it stands.
    func apply(_ account: BareJID, services: [TackyService], api: TackyAPI) {
        let before = gateways(of: account)
        var rows: [GatewayEntry] = []
        for service in services {
            guard var entry = GatewayEntry(account: account, service: service),
                  !rows.contains(where: { $0.jid == entry.jid }) else { continue }
            entry.registered = before.first { $0.jid == entry.jid }?.registered
            rows.append(entry)
        }
        byAccount[account] = rows
        for entry in rows where entry.registers && entry.registered == nil {
            Task { await readRegistration(entry, api: api) }
        }
    }

    func readRegistration(_ entry: GatewayEntry, api: TackyAPI) async {
        guard !linking.contains(entry.id),
              let answer = try? await api.gatewayRegistration(entry.account.rawValue, jid: entry.jid) else { return }
        setRegistered(answer.registered, for: entry)
    }

    func setRegistered(_ registered: Bool, for entry: GatewayEntry) {
        guard var rows = byAccount[entry.account],
              let index = rows.firstIndex(where: { $0.jid == entry.jid }),
              rows[index].registered != registered else { return }
        rows[index].registered = registered
        byAccount[entry.account] = rows
    }

    func entry(_ id: String) -> GatewayEntry? {
        byAccount.values.lazy.flatMap { $0 }.first { $0.id == id }
    }

    func beginLinking(_ entry: GatewayEntry) {
        linking.insert(entry.id)
    }

    func endLinking(_ entry: GatewayEntry) {
        linking.remove(entry.id)
    }
}

// MARK: - A gateway's page

extension GatewayList {
    /// The gateway's commands for its page: linking by registration is Link… and Unlink… already.
    func commands(of entry: GatewayEntry, api: TackyAPI) async -> [TackyAPI.AdhocCommand] {
        guard entry.commands else { return [] }
        let all = (try? await api.adhocList(entry.account.rawValue, jid: entry.jid)) ?? []
        return entry.registers ? all.filter { !["register", "unregister"].contains($0.node) } : all
    }

    /// Unlink the account from the gateway; nil once done, else the refusal in its words.
    func unlink(_ entry: GatewayEntry, api: TackyAPI) async -> String? {
        do {
            try await api.gatewayUnregister(entry.account.rawValue, jid: entry.jid)
            setRegistered(false, for: entry)
            return nil
        } catch {
            return ErrorText.message(error)
        }
    }
}
