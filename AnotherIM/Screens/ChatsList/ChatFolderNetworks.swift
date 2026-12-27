import Foundation

/// The domains a folder's editor knows: the other networks by their gateways', and those its field offers.
@MainActor
struct ChatFolderNetworks {
    private let accounts: Set<BareJID>
    /// linked or not: a rule may still name one unlinked since
    private var networks: [String: ChatNetwork] = [:]
    private var connected: Set<String> = []
    /// the known domains, each with the accounts it is met on
    private var domains: [String: Set<String>] = [:]

    /// the accounts' own domains and those of their chats and contacts; a gateway met in a chat is connected,
    /// whoever's server it is on
    init(chats: [BareJID: [ChatListItem]]) {
        accounts = Set(chats.keys)
        for (account, items) in chats {
            domains[ChatListTagFilter.domain(of: account.rawValue), default: []].insert(account.rawValue)
            for item in items {
                let domain = ChatListTagFilter.domain(of: item.entry.jid)
                guard !domain.isEmpty else { continue }
                domains[domain, default: []].insert(account.rawValue)
                if let network = GatewayDomains.shared.knownNetwork(of: ChatEntry.stripJoin(item.entry.jid), acc: account.rawValue) {
                    networks[domain] = network
                    connected.insert(domain)
                }
            }
        }
    }

    /// with the gateways the accounts' servers list
    func adding(_ gateways: [GatewayEntry]) -> Self {
        var all = self
        for gateway in gateways where accounts.contains(gateway.account) {
            all.networks[gateway.jid] = gateway.network
            guard gateway.isConnected else { continue }
            all.connected.insert(gateway.jid)
            all.domains[gateway.jid, default: []].insert(gateway.account.rawValue)
        }
        return all
    }

    /// the connected ones and those the side names already, those with no name of their own last
    func listed(with rules: ChatFolderRules, on side: ChatFolderRules.Side) -> [String] {
        networks.keys
            .filter { connected.contains($0) || rules.holds(.domain($0), on: side) }
            .sorted { one, two in
                if (networks[one] == .bridge) != (networks[two] == .bridge) { return networks[two] == .bridge }
                let order = title(one).localizedStandardCompare(title(two))
                return order == .orderedSame ? one < two : order == .orderedAscending
            }
    }

    func network(_ domain: String) -> ChatNetwork? {
        networks[domain]
    }

    /// the network's name; the domain where its gateway names none we know
    func title(_ domain: String) -> String {
        guard let network = networks[domain], network != .bridge else { return domain }
        return network.name
    }

    /// what stands under the name: two gateways to one network are told apart by it
    func line(_ domain: String) -> String? {
        networks[domain].map { $0 == .bridge ? $0.name : domain }
    }

    /// the accounts a domain or a `*.` one is met on
    func accounts(on domain: String) -> Set<String> {
        domains.filter { ChatListTagFilter.domainHits([domain], $0.key) }.values.reduce(into: []) { $0.formUnion($1) }
    }

    /// the known domains a typed one may become, those that begin so first
    func completions(_ typed: String, limit: Int = 5) -> [String] {
        var text = typed.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if text.hasPrefix("@") { text.removeFirst() }
        guard !text.isEmpty else { return [] }
        let hits = domains.keys.filter { $0.contains(text) || title($0).lowercased().hasPrefix(text) }
        return Array(hits.sorted { ($0.hasPrefix(text) ? 0 : 1, $0) < ($1.hasPrefix(text) ? 0 : 1, $1) }.prefix(limit))
    }
}
