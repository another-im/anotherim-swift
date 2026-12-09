import Foundation

/// a workspace made or changed: its name, symbol and colour, which chats it takes and which it leaves out.
/// the rules it does not show (chosen chats, domains, pins...) stay as they were
@MainActor
final class ChatWorkspaceEditorModel: ObservableObject {
    static let palette = ["blue", "green", "teal", "purple", "pink", "red", "orange", "grey"]
    static let kinds = ["people", "bots", "groups", "channels", "secret"]

    @Published var name: String
    @Published var symbol: String
    @Published var color: String
    @Published var kinds: Set<String>
    @Published var groups: Set<String>
    @Published var accounts: Set<String>
    @Published var leavesMuted: Bool
    @Published var leavesRead: Bool
    @Published var errorMessage: String?
    @Published private(set) var isWorking = false

    let id: String?
    let rosterGroups: [String]
    let allAccounts: [String]
    private let base: [String: JSONValue]
    private let api: () throws -> TackyAPI

    init(workspace: ChatWorkspace?, rosterGroups: [String], accounts: [String], api: @escaping () throws -> TackyAPI) {
        id = workspace?.id
        let filter = workspace?.filter.objectValue ?? [:]
        base = filter
        name = workspace?.name ?? ""
        symbol = filter["symbol"]?.stringValue ?? ""
        color = filter["color"]?.stringValue ?? "blue"
        kinds = Set(filter["types"]?.stringArray ?? [])
        groups = Set(filter["groups"]?.stringArray ?? [])
        self.accounts = Set(filter["accounts"]?.stringArray ?? [])
        leavesMuted = filter["muted"]?.boolValue == false && filter["muted"] != nil
        leavesRead = filter["unread"]?.boolValue == true
        self.rosterGroups = rosterGroups
        allAccounts = accounts
        self.api = api
    }

    var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// the workspace's filter, whole: what the editor shows replaced, every other key kept
    var filter: [String: JSONValue] {
        var out = base
        let trimmedSymbol = symbol.trimmingCharacters(in: .whitespacesAndNewlines)
        out["symbol"] = trimmedSymbol.isEmpty ? nil : .string(String(trimmedSymbol.prefix(4)))
        out["color"] = .string(color)
        out["types"] = kinds.isEmpty ? nil : .array(Self.kinds.filter(kinds.contains).map(JSONValue.string))
        out["groups"] = groups.isEmpty ? nil : .array(groups.sorted().map(JSONValue.string))
        out["accounts"] = accounts.isEmpty ? nil : .array(accounts.sorted().map(JSONValue.string))
        out["muted"] = leavesMuted ? .bool(false) : nil
        out["unread"] = leavesRead ? .bool(true) : nil
        return out
    }

    /// answers the workspace's id once saved
    func save() async -> String? {
        guard !trimmedName.isEmpty else { return nil }
        isWorking = true
        defer { isWorking = false }
        do {
            let api = try api()
            let saved = ChatWorkspaceStore.saving(try await api.settingGet(ChatWorkspaceStore.setting), id: id, name: trimmedName, filter: filter)
            await api.settingSet(ChatWorkspaceStore.setting, value: saved.raw)
            return saved.id
        } catch {
            errorMessage = XMPPError.from(error).message
            return nil
        }
    }

    func delete() async -> Bool {
        guard let id else { return false }
        isWorking = true
        defer { isWorking = false }
        do {
            let api = try api()
            await api.settingSet(ChatWorkspaceStore.setting, value: ChatWorkspaceStore.removing(try await api.settingGet(ChatWorkspaceStore.setting), id: id))
            return true
        } catch {
            errorMessage = XMPPError.from(error).message
            return false
        }
    }

    /// a kind of chats as the editor names it
    nonisolated static func kindTitle(_ kind: String) -> String {
        switch kind {
        case "people": String(localized: "Workspace.kind.people", defaultValue: "People")
        case "bots": String(localized: "Workspace.kind.bots", defaultValue: "Bots")
        case "groups": String(localized: "ChatsList.folder.groups", defaultValue: "Groups")
        case "channels": String(localized: "Workspace.kind.channels", defaultValue: "Channels")
        default: String(localized: "Workspace.kind.secret", defaultValue: "Secret chats")
        }
    }
}
