import SwiftUI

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
}

struct ChatWorkspaceEditor: View {
    @Environment(\.router) private var router
    @Environment(\.sharedModal) private var modal
    @StateObject private var model: ChatWorkspaceEditorModel
    @State private var confirmingDelete = false
    let onSaved: (String) -> Void

    init(model: ChatWorkspaceEditorModel, onSaved: @escaping (String) -> Void) {
        _model = StateObject(wrappedValue: model)
        self.onSaved = onSaved
    }

    var body: some View {
        Form {
            SharedSection {
                TextField(String(localized: "Workspace.name", defaultValue: "Name"), text: $model.name)
                    .font(SharedStyle.Fonts.body)
                TextField(String(localized: "Workspace.symbol", defaultValue: "Symbol, one emoji or letter"), text: $model.symbol)
                    .font(SharedStyle.Fonts.body)
                colorRow
            }

            SharedSection(header: Text(String(localized: "Workspace.kinds", defaultValue: "Kinds of chats"))) {
                ForEach(ChatWorkspaceEditorModel.kinds, id: \.self) { kind in
                    Toggle(Self.kindTitle(kind), isOn: binding(kind, in: \.kinds))
                }
            }

            if !model.rosterGroups.isEmpty {
                SharedSection(header: Text(String(localized: "Workspace.groups", defaultValue: "Contact groups"))) {
                    ForEach(model.rosterGroups, id: \.self) { group in
                        Toggle(group, isOn: binding(group, in: \.groups))
                    }
                }
            }

            if model.allAccounts.count > 1 {
                SharedSection(header: Text(String(localized: "Workspace.accounts", defaultValue: "Accounts"))) {
                    ForEach(model.allAccounts, id: \.self) { account in
                        Toggle(account, isOn: binding(account, in: \.accounts))
                    }
                }
            }

            SharedSection(
                header: Text(String(localized: "Workspace.leaveOut", defaultValue: "Leave out")),
                footer: Text(String(
                    localized: "Workspace.rulesNote",
                    defaultValue: "With nothing chosen in a section, it takes every chat. A chat shows when it fits every section."
                ))
            ) {
                Toggle(String(localized: "Workspace.leaveMuted", defaultValue: "Muted chats"), isOn: $model.leavesMuted)
                Toggle(String(localized: "Workspace.leaveRead", defaultValue: "Read chats"), isOn: $model.leavesRead)
            }

            if model.id != nil {
                SharedSection {
                    Button(String(localized: "Workspace.delete", defaultValue: "Delete workspace"), role: .destructive) {
                        confirmingDelete = true
                    }
                }
            }
        }
        .tint(SharedStyle.Colors.Elements.active)
        .disabled(model.isWorking)
        .sharedPageBar(title: model.id == nil ? String(localized: "Workspace.new", defaultValue: "New workspace") : model.trimmedName) {
            Button(String(localized: .globalSave)) {
                Task {
                    guard let id = await model.save() else { return }
                    onSaved(id)
                    close()
                }
            }
            .disabled(model.trimmedName.isEmpty || model.isWorking)
            .fontWeight(.semibold)
        }
        .confirmationDialog(
            String(localized: "Workspace.deleteTitle", defaultValue: "Delete this workspace?"),
            isPresented: $confirmingDelete,
            titleVisibility: .visible
        ) {
            Button(String(localized: "Workspace.delete", defaultValue: "Delete workspace"), role: .destructive) {
                Task {
                    if await model.delete() { close() }
                }
            }
        } message: {
            Text(String(localized: "Workspace.deleteMessage", defaultValue: "Its chats stay in your other workspaces, on all your devices"))
        }
        .alert(
            .globalError,
            isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })
        ) {
            Button(.globalOk, role: .cancel) {}
        } message: {
            Text(model.errorMessage ?? "")
        }
    }

    private var colorRow: some View {
        HStack(spacing: SharedStyle.Space.x8) {
            ForEach(ChatWorkspaceEditorModel.palette, id: \.self) { name in
                let tint = ChatWorkspace(id: "", name: "", symbol: nil, color: name).tint
                Button {
                    model.color = name
                } label: {
                    Circle()
                        .fill(tint)
                        .frame(width: SharedStyle.Fonts.element(24), height: SharedStyle.Fonts.element(24))
                        .overlay {
                            if model.color == name {
                                Image(systemName: "checkmark")
                                    .font(SharedStyle.Fonts.caption.weight(.bold))
                                    .foregroundStyle(.white)
                            }
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(name)
                .accessibilityAddTraits(model.color == name ? .isSelected : [])
            }
        }
        .padding(.vertical, SharedStyle.Space.x4)
    }

    private func binding(_ value: String, in set: ReferenceWritableKeyPath<ChatWorkspaceEditorModel, Set<String>>) -> Binding<Bool> {
        Binding(
            get: { model[keyPath: set].contains(value) },
            set: { on in
                if on { model[keyPath: set].insert(value) } else { model[keyPath: set].remove(value) }
            }
        )
    }

    private func close() {
        if let modal {
            modal.close(from: router)
        } else {
            router.dismissScreen()
        }
    }

    static func kindTitle(_ kind: String) -> String {
        switch kind {
        case "people": String(localized: "Workspace.kind.people", defaultValue: "People")
        case "bots": String(localized: "Workspace.kind.bots", defaultValue: "Bots")
        case "groups": String(localized: "ChatsList.folder.groups", defaultValue: "Groups")
        case "channels": String(localized: "Workspace.kind.channels", defaultValue: "Channels")
        default: String(localized: "Workspace.kind.secret", defaultValue: "Secret chats")
        }
    }
}
