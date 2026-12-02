import Foundation

/// What the list shows from every row the backend gave: per account, the rows of the workspace and the tab
/// (a search looks through every chat), the tabs (the built-in ones and the roster's groups), the tab
/// actually shown, and how many chats in each tab and each workspace alert.
@MainActor
struct ChatListView: Equatable {
    var chats: [BareJID: [ChatListItem]] = [:]
    var folders: [ChatListFolder] = []
    var shownFolder = ChatListFolder.allID
    var folderCounts: [String: Int] = [:]
    var workspaceCounts: [String: Int] = [:]

    struct Input {
        let rows: [BareJID: [String: ChatListItem]]
        let search: String
        let folder: String
        let workspaces: [ChatWorkspace]
        let workspace: String
        let now: Date
        let isBlocked: (String, BareJID) -> Bool
        let draftWords: (ChatListItem) -> String
    }

    init(_ input: Input) {
        let query = input.search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        // a search looks through every chat; otherwise the workspace and its tab decide
        let folder = query.isEmpty ? input.folder : ChatListFolder.allID
        let workspace = query.isEmpty ? input.workspaces.first { $0.id == input.workspace && !$0.isEverything } : nil
        var rosterGroups: Set<String> = []
        var inWorkspace: [(BareJID, [ChatListItem])] = []
        for (owner, rows) in input.rows {
            let items = rows.values.filter { item in
                guard !input.isBlocked(item.entry.bareJID, owner) else { return false }
                let draft = input.draftWords(item)
                guard let workspace else { return ChatsListViewModel.isShown(item.entry, draft: draft, searching: !query.isEmpty) }
                guard workspace.holds(item.entry, account: owner.rawValue, at: input.now) else { return false }
                return ChatsListViewModel.isShown(item.entry, draft: draft, searching: false) || workspace.picksWithoutConversation(item.entry)
            }
            if input.workspace == ChatWorkspace.everythingID {
                for item in items {
                    rosterGroups.formUnion(item.entry.raw["groups"].stringArray)
                }
            }
            inWorkspace.append((owner, items))
        }
        folders = ChatListFolder.builtIn + rosterGroups.sorted { $0.localizedStandardCompare($1) == .orderedAscending }.map(ChatListFolder.rosterGroup)
        shownFolder = folders.contains { $0.id == folder } ? folder : ChatListFolder.allID
        for (owner, items) in inWorkspace {
            for item in items where ChatsListViewModel.alertsUnread(item.entry, at: input.now) {
                for candidate in folders where ChatsListViewModel.folder(candidate.id, shows: item) {
                    folderCounts[candidate.id, default: 0] += 1
                }
            }
            let shown = items.filter { item in
                guard query.isEmpty else {
                    return item.entry.bareJID.lowercased().contains(query)
                        || item.displayName.lowercased().contains(query)
                        || ChatMessagePreview.text(for: item.entry).lowercased().contains(query)
                }
                return ChatsListViewModel.folder(shownFolder, shows: item)
            }
            if !shown.isEmpty {
                chats[owner] = ChatsListViewModel.sorted(shown)
            }
        }
        workspaceCounts = Self.workspaceCounts(input)
    }

    /// per workspace, how many of its chats have something unread that alerts
    private static func workspaceCounts(_ input: Input) -> [String: Int] {
        let own = input.workspaces.filter { !$0.isEverything }
        var counts: [String: Int] = [:]
        for (owner, rows) in input.rows {
            for item in rows.values where ChatsListViewModel.isShown(item.entry, searching: false)
                && !input.isBlocked(item.entry.bareJID, owner)
                && ChatsListViewModel.alertsUnread(item.entry, at: input.now) {
                counts[ChatWorkspace.everythingID, default: 0] += 1
                for workspace in own where workspace.holds(item.entry, account: owner.rawValue, at: input.now) {
                    counts[workspace.id, default: 0] += 1
                }
            }
        }
        return counts
    }
}
