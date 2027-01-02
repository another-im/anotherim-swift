import Foundation

/// The user's own folders made, changed and deleted, and every folder put in order; the built-in three are nobody's to change.
extension ChatsListViewModel {
    var ownFolders: [ChatListFolder] {
        folders.filter { !$0.builtin }
    }

    func unreadCount(of folder: ChatListFolder) -> Int {
        folder.unread(in: folderUnreadCounts)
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
        await loadFolders()
        if id == nil { selectFolder(saved) }
    }

    func deleteFolder(_ id: String) async throws {
        try await appEnv.api().changeFolders { $0.remove(id) }
        if activeFolderID == id { selectFolder(ChatListFolder.allID) }
        await loadFolders()
    }

    /// an installation setting, the strip's ids in the user's order; empty until one is moved
    nonisolated static let folderOrderSetting = "anotherim_folder_order"

    /// The strip in this order, drawn at once; the order is this device's alone.
    func orderFolders(_ ids: [String]) {
        folderOrder = ids
        folderSettingsChanged()
        guard let api = try? appEnv.api() else { return }
        Task { await api.settingSet(Self.folderOrderSetting, value: JSONValue.array(ids.map { .string($0) }).serialized()) }
    }

    // MARK: - One list or a section for each account

    /// an installation setting, the ids of the built-in folders and the bridges' tabs that are split
    nonisolated static let splitFoldersSetting = "anotherim_split_folders"

    /// with one account there is nothing to split
    var canSplitFolders: Bool {
        allChats.count > 1
    }

    func isSplit(_ id: String) -> Bool {
        folders.first { $0.id == id }?.isSplit ?? false
    }

    /// An own folder keeps it in its record, on every device; any other on this one.
    func setSplit(_ folder: ChatListFolder, _ isSplit: Bool) async {
        guard let api = try? appEnv.api() else { return }
        guard folder.builtin else {
            try? await api.changeFolders { list in
                guard let record = list.records.first(where: { $0.id == folder.id }) else { throw TackyWorkspacesError.gone }
                var filter = record.filter.objectValue
                filter[ChatListFolder.splitKey] = isSplit ? true : nil
                _ = list.save(id: record.id, name: record.name, filter: .object(filter))
            }
            await loadFolders()
            return
        }
        if isSplit { splitFolders.insert(folder.id) } else { splitFolders.remove(folder.id) }
        folderSettingsChanged()
        await api.settingSet(Self.splitFoldersSetting, value: JSONValue.array(splitFolders.sorted().map { .string($0) }).serialized())
    }

    /// Read before the first rows land: they are drawn once, the way they stay.
    func readFolderSettings() async {
        guard !hasReadFolderSettings, let api = try? appEnv.api(),
              let split = try? await api.settingGet(Self.splitFoldersSetting),
              let order = try? await api.settingGet(Self.folderOrderSetting) else { return }
        hasReadFolderSettings = true
        splitFolders = Set((try? JSONValue.parse(split))?.stringArray ?? [])
        folderOrder = (try? JSONValue.parse(order))?.stringArray ?? []
        folderSettingsChanged()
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

    /// the contact groups of every account's chats and contacts
    var folderGroups: [String] {
        Set(allChats.values.flatMap { $0.values.flatMap { $0.entry.raw["groups"].stringArray } })
            .filter { !$0.isEmpty }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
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
