import Foundation

/// The other networks a folder's editor knows, by their gateways' domains.
@MainActor
struct ChatFolderNetworks {
    private let accounts: Set<BareJID>
    /// linked or not: a rule may still name one unlinked since
    private var networks: [String: ChatNetwork] = [:]
    private var connected: Set<String> = []

    /// a gateway met in a chat is connected, whoever's server it is on
    init(chats: [BareJID: [ChatListItem]]) {
        accounts = Set(chats.keys)
        for (account, items) in chats {
            for item in items {
                let domain = ChatListTagFilter.domain(of: item.entry.jid)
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
}
