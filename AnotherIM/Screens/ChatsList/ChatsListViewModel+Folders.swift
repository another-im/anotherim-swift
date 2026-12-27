import Foundation

/// The user's own folders made, changed, put in order and deleted; the built-in three are nobody's to change.
extension ChatsListViewModel {
    var ownFolders: [ChatListFolder] {
        folders.filter { !$0.builtin }
    }

    /// the count beside a folder's name; All's is the Chats tab's own
    func unreadCount(of folder: ChatListFolder) -> Int {
        folder.id == ChatListFolder.allID ? 0 : folderUnreadCounts[folder.id] ?? 0
    }

    /// a folder picked from outside the list: an open search, which looks past the folders, gives way to it
    func openFolder(_ id: String) {
        searchString = ""
        isSearchOpen = false
        selectFolder(id)
    }

    func rules(ofFolder id: String) -> ChatFolderRules {
        let record = (try? appEnv.api())?.sync.folders.records.first { $0.id == id }
        return record.map { ChatFolderRules($0.filter) } ?? ChatFolderRules()
    }

    /// Make a folder, in front once made, or change the one `id` names.
    func saveFolder(id: String?, name: String, rules: ChatFolderRules) async throws {
        let filter = rules.filter
        let saved = try await appEnv.api().changeFolders { list in
            guard let saved = list.save(id: id, name: name, filter: filter) else { throw TackyWorkspacesError.gone }
            return saved
        }
        // under a new id when it changed accounts
        let isInFront = id == nil || activeFolderID == id
        await loadFolders()
        if saved != id, isInFront { selectFolder(saved) }
    }

    func deleteFolder(_ id: String) async throws {
        try await appEnv.api().changeFolders { $0.remove(id) }
        if activeFolderID == id { selectFolder(ChatListFolder.allID) }
        await loadFolders()
    }

    /// The own folders in this order, drawn at once; the order is this device's alone, as in anotherim-js.
    func orderFolders(_ ids: [String]) async throws {
        let own = ownFolders
        folders = folders.filter(\.builtin) + ids.compactMap { id in own.first { $0.id == id } }
        defer { Task { await loadFolders() } }
        try await appEnv.api().changeFolders { $0.order(ids) }
    }

    // MARK: - What a folder can name

    var folderAccounts: [String] {
        allChats.keys.map { $0.rawValue.lowercased() }.sorted()
    }

    var folderNetworks: ChatFolderNetworks {
        ChatFolderNetworks(chats: allChats.mapValues { Array($0.values) })
    }

    /// ask the servers for the gateways the editor names
    func learnFolderGateways() async {
        guard let api = try? appEnv.xmppRuntime().api else { return }
        for account in allChats.keys.sorted() {
            await GatewayList.shared.learn(account, api: api)
        }
    }

    /// the contact groups of the accounts' chats and contacts, each with the accounts it is on
    var folderGroups: [String: Set<String>] {
        var groups: [String: Set<String>] = [:]
        for (account, items) in allChats {
            for group in items.values.flatMap({ $0.entry.raw["groups"].stringArray }) where !group.isEmpty {
                groups[group, default: []].insert(account.rawValue)
            }
        }
        return groups
    }

    /// every account's chats, by name (anotherim-js's candidates: listed, no private chats of a room)
    var folderChats: [ChatListItem] {
        allChats.values
            .flatMap { $0.values.filter { ChatsListViewModel.isListed($0.entry) && !$0.entry.isPrivateInRoom } }
            .sorted { one, two in
                let order = one.displayName.localizedStandardCompare(two.displayName)
                return order == .orderedSame ? one.id < two.id : order == .orderedAscending
            }
    }
}
