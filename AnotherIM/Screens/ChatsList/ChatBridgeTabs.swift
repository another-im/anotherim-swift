import Foundation

/// The tabs the chat list has by itself, one for each bridge the accounts are connected to that has a chat or a
/// contact in it. Worked out on this device from the rows and the gateways' answers: no folder of the synced list, so
/// no other device or anotherim-js sees them.
@MainActor
struct ChatBridgeTabs {
    struct Tab: Equatable {
        let domain: String
        let folder: ChatListFolder
    }

    /// what is known of a domain on one account
    private enum Standing {
        case unknown, noBridge
        case bridge(ChatNetwork)
    }

    /// the domains of the listed chats and contacts, per account
    var domains: [BareJID: Set<String>] = [:]
    /// the connected bridges by their domains; as the last run left them until each is asked again
    private(set) var networks: [String: ChatNetwork] = [:]
    var asked: [BareJID: Set<String>] = [:]
    /// the accounts whose gateways were asked this session: what has not answered by then is judged by the chats
    var heard: Set<BareJID> = []
    var hasRead = false

    /// Take the gateways' answers in; an unknown one stays as it was. True when a bridge came or went.
    mutating func settle() -> Bool {
        var next = networks
        for domain in Set(domains.values.flatMap { $0 }) {
            var isUnknown = false
            var network: ChatNetwork?
            for (account, names) in domains where names.contains(domain) {
                switch standing(of: domain, on: account) {
                case .unknown: isUnknown = true
                case .noBridge: break
                case .bridge(let found): network = found
                }
            }
            if network != nil || !isUnknown { next[domain] = network }
        }
        guard next != networks else { return false }
        networks = next
        return true
    }

    /// The account's own gateways say whether it is linked; one elsewhere, or one that does not say, is connected once a chat goes through it.
    private func standing(of domain: String, on account: BareJID) -> Standing {
        let list = GatewayList.shared
        guard list.isLoaded(account) || heard.contains(account) else { return .unknown }
        if let gateway = list.gateways(of: account).first(where: { $0.jid == domain }) {
            if gateway.isConnected { return .bridge(gateway.network) }
            guard gateway.registered == nil else { return .noBridge }
            return heard.contains(account) ? .bridge(gateway.network) : .unknown
        }
        guard let known = GatewayDomains.shared.knownGateway(domain, acc: account.rawValue) else { return .unknown }
        return known.map(Standing.bridge) ?? .noBridge
    }

    /// The tabs by name, those with no name of their own last; none for a bridge an own folder shows alone already.
    func tabs(besides own: [TackyTypes.Tag]) -> [Tab] {
        let shown = Set(own.compactMap { ChatFolderRules($0.filter.raw).onlyDomain })
        let listed = Set(domains.values.flatMap { $0 })
        let bridges = networks.filter { listed.contains($0.key) && !shown.contains($0.key) }
        func name(_ domain: String, _ network: ChatNetwork) -> String {
            network == .bridge ? domain : network.name
        }
        let names = (own.map(\.name) + bridges.map(name)).map { $0.lowercased() }
        return bridges
            .sorted { one, two in
                if (one.value == .bridge) != (two.value == .bridge) { return two.value == .bridge }
                let order = name(one.key, one.value).localizedStandardCompare(name(two.key, two.value))
                return order == .orderedSame ? one.key < two.key : order == .orderedAscending
            }
            .map { domain, network in
                let name = name(domain, network)
                let isTaken = network != .bridge && names.filter { $0 == name.lowercased() }.count > 1
                let title = isTaken ? "\(name) · \(domain)" : name
                return Tab(domain: domain, folder: ChatListFolder(id: "bridge." + domain, name: title, builtin: true, icon: .network(network)))
            }
    }

    /// the bridge an own folder shows alone
    func network(of tag: TackyTypes.Tag) -> ChatNetwork? {
        ChatFolderRules(tag.filter.raw).onlyDomain.flatMap { networks[$0] }
    }

    // MARK: - This device's copy

    /// an installation setting beside the open folder's: the strip is whole from the start, and offline
    static let setting = "anotherim_bridge_tabs"

    var kept: String {
        JSONValue.object(networks.mapValues { .string($0.rawValue) }).serialized()
    }

    /// what the last run knew, under what this one learned already
    mutating func take(_ text: String) {
        guard let kept = try? JSONValue.parse(text) else { return }
        networks.merge(kept.objectValue.compactMapValues { $0.string.flatMap(ChatNetwork.init(rawValue:)) }) { mine, _ in mine }
    }
}

extension ChatsListViewModel {
    /// Ask what the account's domains are, each once a session: its server's gateways and how it stands with them, then
    /// the domains that server does not list. Nothing is asked for an account all of whose chats are on its own server.
    func askBridges(of owner: BareJID, again: Bool = false) {
        if again { bridges.asked[owner] = nil }
        let new = bridges.domains[owner, default: []]
            .subtracting(bridges.asked[owner, default: []])
            .subtracting([ChatListTagFilter.domain(of: owner.rawValue)])
        guard !new.isEmpty, let api = try? appEnv.api() else { return }
        bridges.asked[owner, default: []].formUnion(new)
        Task { [weak self] in
            await GatewayList.shared.learn(owner, api: api)
            self?.bridges.heard.insert(owner)
            self?.bridgesLearned()
            let listed = Set(GatewayList.shared.gateways(of: owner).map(\.jid))
            for domain in new.subtracting(listed) where GatewayDomains.shared.knownGateway(domain, acc: owner.rawValue) == nil {
                Task { [weak self] in
                    _ = await GatewayDomains.shared.kind(of: domain, acc: owner.rawValue, api: api)
                    self?.bridgesLearned()
                }
            }
        }
    }

    func readBridges() async {
        guard !bridges.hasRead, let api = try? appEnv.api(), let text = try? await api.settingGet(ChatBridgeTabs.setting) else { return }
        bridges.hasRead = true
        bridges.take(text)
        _ = bridges.settle()
    }

    func keepBridges() {
        guard let api = try? appEnv.api() else { return }
        let text = bridges.kept
        Task { await api.settingSet(ChatBridgeTabs.setting, value: text) }
    }
}
