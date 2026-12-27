import SwiftUI

/// A folder made or changed, a form in a sheet: its name, what it shows and what it leaves out, each a list a picker
/// adds to; muted, read and offline ones left out by a switch; Delete for one that exists.
struct ChatFolderEditor: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var gateways = GatewayList.shared
    let viewModel: ChatsListViewModel
    let folder: ChatListFolder?
    @State private var known: ChatFolderNetworks
    @State private var name: String
    @State private var rules: ChatFolderRules
    @State private var chats: [String: ChatListItem]
    @State private var picking: Picking?
    @State private var deletedFolder: ChatListFolder?
    @State private var isWorking = false
    @State private var errorMessage: String?

    private static let nameLimit = 32

    private enum Picking: Identifiable {
        case shown, leftOut

        var id: Self { self }
        var side: ChatFolderRules.Side { self == .shown ? .shown : .leftOut }
    }

    init(viewModel: ChatsListViewModel, folder: ChatListFolder?) {
        self.viewModel = viewModel
        self.folder = folder
        _known = State(initialValue: viewModel.folderNetworks)
        _name = State(initialValue: folder?.name ?? "")
        _rules = State(initialValue: folder.map { viewModel.rules(ofFolder: $0.id) } ?? ChatFolderRules())
        _chats = State(initialValue: Dictionary(viewModel.folderChats.map { (ChatListTagFilter.chatKey($0.entry.jid), $0) }, uniquingKeysWith: { first, _ in first }))
    }

    var body: some View {
        KitFormSheet(
            title: folder == nil ? String(localized: "Folder.new.title", defaultValue: "New folder") : String(localized: "Folder.edit.title", defaultValue: "Edit folder"),
            confirmTitle: String(localized: .globalSave),
            canConfirm: !trimmedName.isEmpty,
            isWorking: isWorking,
            error: errorMessage,
            onCancel: { dismiss() },
            onConfirm: save,
            content: { fields }
        )
        .disabled(isWorking)
        .task { await viewModel.learnFolderGateways() }
        .sharedSheet(item: $picking) { picking in
            ChatFolderPicker(viewModel: viewModel, side: picking.side, rules: rules) { rules = $0 }
        }
        .folderDeletion($deletedFolder, viewModel: viewModel) { dismiss() }
    }

    private var networks: ChatFolderNetworks {
        known.adding(gateways.byAccount.values.flatMap { $0 })
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @ViewBuilder private var fields: some View {
        KitSection(title: String(localized: "Folder.name", defaultValue: "Name")) {
            TextField(String(localized: "Folder.name.placeholder", defaultValue: "Work, Family, Games…"), text: $name)
                .font(SharedStyle.Fonts.body)
                .accessibilityLabel(String(localized: "Folder.name", defaultValue: "Name"))
                .onChange(of: name) { _, typed in
                    if typed.count > Self.nameLimit { name = String(typed.prefix(Self.nameLimit)) }
                }
        }
        KitSection(
            title: String(localized: "Folder.shown", defaultValue: "Shown"),
            note: note
        ) {
            rows(.shown)
            KitActionRow(title: String(localized: "Folder.add", defaultValue: "Add chats…")) { picking = .shown }
        }
        KitSection(
            title: String(localized: "Folder.leftOut", defaultValue: "Left out"),
            note: String(localized: "Folder.precedence", defaultValue: "Left out wins, then the chats added by name. Any other has to fit the kind, account, group and domain you picked")
        ) {
            rows(.leftOut)
            KitActionRow(title: String(localized: "Folder.leaveOut", defaultValue: "Leave out chats…")) { picking = .leftOut }
            KitToggleRow(title: String(localized: "Folder.muted", defaultValue: "Muted chats"), isOn: $rules.leavesMuted)
            KitToggleRow(title: String(localized: "Folder.read", defaultValue: "Read chats"), isOn: $rules.leavesRead)
            KitToggleRow(title: String(localized: "Folder.offline", defaultValue: "Offline contacts"), isOn: $rules.leavesOffline)
        }
        if let older = rules.older {
            KitSection(title: String(localized: "Folder.older", defaultValue: "Older filters")) {
                removable(older) { rules.dropOlder() }
            }
        }
        if let folder {
            Section {
                KitActionRow(title: String(localized: "Folder.menu.delete", defaultValue: "Delete folder…"), role: .destructive) { deletedFolder = folder }
            }
        }
    }

    /// no rule, or where the folder is kept when that is not every account's devices
    private var note: String? {
        guard !rules.isEmpty else { return String(localized: "Folder.noRule", defaultValue: "No rule: every chat of every account") }
        return switch TackyWorkspaces.home(of: rules.filter) {
        case .everywhere: nil
        case .account(let name): viewModel.folderAccounts.count > 1 ? String(localized: "Folder.home.account", defaultValue: "Synced to \(name) only") : nil
        case .device: String(localized: "Folder.home.device", defaultValue: "On this device only: a folder of more than one account is not synced")
        }
    }

    /// the only account there is goes without saying
    private func items(_ side: ChatFolderRules.Side) -> [ChatFolderRules.Item] {
        let items = rules.items(side)
        guard items.count > 1, let account = viewModel.folderAccounts.first, viewModel.folderAccounts.count == 1 else { return items }
        return items.filter { $0 != .account(account) }
    }

    private func rows(_ side: ChatFolderRules.Side) -> some View {
        let networks = networks
        return ForEach(items(side), id: \.self) { item in
            removable(title(item, networks), subtitle: subtitle(item, networks)) { rules.set(item, on: side, to: false) } leading: {
                ChatFolderItemPicture(item: item, chat: chat(item), network: item.domain.flatMap(networks.network))
            }
            .alignmentGuide(.listRowSeparatorLeading) { _ in ChatFolderItemPicture.width(chat: chat(item)) + SharedStyle.Space.x12 }
        }
    }

    private func chat(_ item: ChatFolderRules.Item) -> ChatListItem? {
        if case .chat(let key) = item { chats[key] } else { nil }
    }

    private func title(_ item: ChatFolderRules.Item, _ networks: ChatFolderNetworks) -> String {
        chat(item)?.displayName ?? item.domain.map(networks.title) ?? item.title
    }

    private func subtitle(_ item: ChatFolderRules.Item, _ networks: ChatFolderNetworks) -> String? {
        guard case .chat(let key) = item else { return item.domain.flatMap(networks.line) ?? item.caption }
        return title(item, networks) == key ? nil : key
    }

    private func removable(_ title: String, subtitle: String? = nil, onRemove: @escaping () -> Void, @ViewBuilder leading: @escaping () -> some View = { EmptyView() }) -> some View {
        KitRow(title: title, subtitle: subtitle, leading: leading) {
            Button(action: onRemove) {
                Image(systemName: "xmark.circle.fill")
                    .font(SharedStyle.Fonts.glyph)
                    .foregroundStyle(Color(.tertiaryLabel))
                    .frame(minWidth: SharedStyle.Size.hitTarget, minHeight: SharedStyle.Size.hitTarget, alignment: .trailing)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "Folder.remove", defaultValue: "Remove"))
        }
        .listRowInsets(SharedStyle.Row.insets)
    }

    private func save() {
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                try await viewModel.saveFolder(id: folder?.id, name: trimmedName, rules: rules)
                dismiss()
            } catch {
                errorMessage = XMPPError.from(error).message
            }
        }
    }
}

/// What a folder shows or leaves out, picked: the kinds of chats, the networks connected, the accounts, the contact
/// groups and the domains first, then every chat by name; the search narrows them all.
struct ChatFolderPicker: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var gateways = GatewayList.shared
    let side: ChatFolderRules.Side
    let onDone: (ChatFolderRules) -> Void
    @State private var rules: ChatFolderRules
    @State private var query = ""
    @State private var domain = ""
    @FocusState private var isDomainFocused: Bool
    @State private var known: ChatFolderNetworks
    private let accounts: [String]
    private let groups: [String: Set<String>]
    private let chats: [ChatListItem]

    private static let domainField = "domainField"

    init(viewModel: ChatsListViewModel, side: ChatFolderRules.Side, rules: ChatFolderRules, onDone: @escaping (ChatFolderRules) -> Void) {
        self.side = side
        self.onDone = onDone
        _rules = State(initialValue: rules)
        _known = State(initialValue: viewModel.folderNetworks)
        accounts = viewModel.folderAccounts
        groups = side == .shown ? viewModel.folderGroups : [:]
        chats = viewModel.folderChats
    }

    var body: some View {
        ScrollViewReader { proxy in
            KitFormSheet(
                title: side == .shown ? String(localized: "Folder.add.title", defaultValue: "Add chats") : String(localized: "Folder.leaveOut.title", defaultValue: "Leave out chats"),
                confirmTitle: String(localized: "Folder.done", defaultValue: "Done"),
                search: $query,
                onCancel: { dismiss() },
                onConfirm: done,
                content: { sections }
            )
            // the completions stand under the field, clear of the keyboard
            .onChange(of: isDomainFocused) { _, isFocused in
                guard isFocused else { return }
                withAnimation(SharedStyle.Motion.bar) { proxy.scrollTo(Self.domainField, anchor: .top) }
            }
        }
    }

    private var needle: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    @ViewBuilder private var sections: some View {
        let networks = known.adding(gateways.byAccount.values.flatMap { $0 })
        let listed = networks.listed(with: rules, on: side)
        section(String(localized: "Folder.kinds", defaultValue: "Kinds of chat"), ChatFolderRules.kinds.map(ChatFolderRules.Item.kind))
        networkRows(listed, networks)
        if accounts.count > 1 {
            section(String(localized: "Folder.accounts", defaultValue: "Accounts"), accounts.map(ChatFolderRules.Item.account))
        }
        section(String(localized: "Folder.groups", defaultValue: "Contact groups"), groups.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }.map(ChatFolderRules.Item.group))
        domains(besides: listed, networks)
        chatRows
    }

    @ViewBuilder
    private func section(_ title: String, _ items: [ChatFolderRules.Item]) -> some View {
        let shown = items.filter { needle.isEmpty || $0.title.lowercased().contains(needle) }
        if !shown.isEmpty {
            KitSection(title: title) {
                ForEach(shown, id: \.self) { row($0) }
            }
        }
    }

    @ViewBuilder
    private func networkRows(_ listed: [String], _ networks: ChatFolderNetworks) -> some View {
        let shown = listed.filter { needle.isEmpty || networks.title($0).lowercased().contains(needle) || $0.contains(needle) }
        if !shown.isEmpty {
            KitSection(title: String(localized: "Networks.title", defaultValue: "Networks")) {
                ForEach(shown, id: \.self) { domainRow($0, networks) {} }
            }
        }
    }

    /// the domains named, the field and, while one is typed, the known ones it may be
    @ViewBuilder
    private func domains(besides listed: [String], _ networks: ChatFolderNetworks) -> some View {
        let named = rules.items(side).compactMap(\.domain).filter { !listed.contains($0) }
        if needle.isEmpty {
            KitSection(title: String(localized: "Folder.domains", defaultValue: "Domains")) {
                ForEach(named, id: \.self) { domainRow($0, networks) {} }
                HStack(spacing: SharedStyle.Space.x12) {
                    TextField("company.org, *.company.org", text: $domain)
                        .font(SharedStyle.Fonts.body)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .focused($isDomainFocused)
                        .onSubmit(addDomain)
                        .accessibilityLabel(String(localized: "Folder.domain", defaultValue: "Domain"))
                    Button(String(localized: "Folder.domain.add", defaultValue: "Add"), action: addDomain)
                        .font(SharedStyle.Fonts.body)
                        .disabled(ChatFolderRules.domain(domain) == nil)
                }
                .id(Self.domainField)
                .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
                ForEach(networks.completions(domain).filter { !named.contains($0) }, id: \.self) { domainRow($0, networks) { domain = "" } }
            }
        }
    }

    @ViewBuilder private var chatRows: some View {
        let shown = chats.filter { needle.isEmpty || $0.displayName.lowercased().contains(needle) || $0.entry.jid.lowercased().contains(needle) }
        if !shown.isEmpty {
            KitSection(title: String(localized: "Folder.chats", defaultValue: "Chats")) {
                ForEach(shown) { chat in
                    let key = ChatListTagFilter.chatKey(chat.entry.jid)
                    row(.chat(key), chat: chat, line: accounts.count > 1 ? "\(key) · \(chat.owner.rawValue)" : key)
                }
            }
        }
    }

    private func domainRow(_ domain: String, _ networks: ChatFolderNetworks, onTap: @escaping () -> Void) -> some View {
        row(.domain(domain), title: networks.title(domain), line: networks.line(domain), network: networks.network(domain), onTap: onTap)
    }

    private func row(
        _ item: ChatFolderRules.Item, chat: ChatListItem? = nil, title: String? = nil, line: String? = nil, network: ChatNetwork? = nil,
        onTap: @escaping () -> Void = {}
    ) -> some View {
        let account = chat?.owner.rawValue.lowercased() ?? ""
        let isPicked = rules.holds(item, on: side, account: account)
        return KitPickRow(
            title: chat?.displayName ?? title ?? item.title,
            isPicked: isPicked,
            onTap: {
                rules.set(item, on: side, account: account, owners: owners(item), to: !isPicked)
                onTap()
            },
            picture: { ChatFolderItemPicture(item: item, chat: chat, network: network) },
            line: { if let line { Text(line) } }
        )
        .listRowInsets(EdgeInsets())
        .alignmentGuide(.listRowSeparatorLeading) { _ in SharedStyle.Space.x16 + ChatFolderItemPicture.width(chat: chat) + SharedStyle.Space.x12 }
    }

    private func addDomain() {
        guard let named = ChatFolderRules.domain(domain) else { return }
        rules.set(.domain(named), on: side, owners: owners(.domain(named)), to: true)
        domain = ""
    }

    /// the accounts a network, a domain or a group is met on; one met on every account is nobody's in particular
    private func owners(_ item: ChatFolderRules.Item) -> [String] {
        let found: Set<String> = switch item {
        case .group(let name): groups[name] ?? []
        case .domain(let name): known.adding(gateways.byAccount.values.flatMap { $0 }).accounts(on: name)
        case .kind, .account, .chat: []
        }
        return accounts.count > 1 && found.isSuperset(of: accounts) ? [] : found.sorted()
    }

    /// a domain typed and not added yet counts too
    private func done() {
        addDomain()
        onDone(rules)
        dismiss()
    }
}

/// A rule's tile, a network's mark or a chat's picture.
private struct ChatFolderItemPicture: View {
    @EnvironmentObject private var avatars: AvatarService
    let item: ChatFolderRules.Item
    let chat: ChatListItem?
    var network: ChatNetwork?

    static func width(chat: ChatListItem?) -> CGFloat {
        SharedStyle.Fonts.element(chat?.peer == nil ? SharedStyle.Size.tile : SharedListRowIconSize.small.size)
    }

    var body: some View {
        if let chat, let peer = chat.peer {
            KitAvatar(avatars: avatars, jid: peer, account: chat.owner, size: .small, name: chat.isSelfChat ? nil : chat.displayName, isRoom: chat.entry.isRoom)
        } else if let network {
            GatewayMark(network: network, side: Self.width(chat: nil))
        } else {
            KitIconTile(systemImage: item.symbol, tint: item.tint)
        }
    }
}

private extension ChatFolderRules.Item {
    var domain: String? {
        if case .domain(let name) = self { name } else { nil }
    }

    var title: String {
        switch self {
        case .kind("people"): String(localized: "Folder.kind.people", defaultValue: "People")
        case .kind("groups"): String(localized: "Folder.kind.groups", defaultValue: "Groups")
        case .kind("rooms"): String(localized: "Folder.kind.rooms", defaultValue: "Rooms")
        case .kind("channels"): String(localized: "Folder.kind.channels", defaultValue: "Channels")
        case .kind("bots"): String(localized: "Folder.kind.bots", defaultValue: "Bots")
        case .kind("secret"): String(localized: "Folder.kind.secret", defaultValue: "Secret chats")
        case .kind(let name), .account(let name), .group(let name), .domain(let name), .chat(let name): name
        }
    }

    /// what the thing is, under its name in the editor's list
    var caption: String? {
        switch self {
        case .kind, .chat: nil
        case .account: String(localized: "Folder.caption.account", defaultValue: "Account")
        case .group: String(localized: "Folder.caption.group", defaultValue: "Contact group")
        case .domain: String(localized: "Folder.domain", defaultValue: "Domain")
        }
    }

    var symbol: String {
        switch self {
        case .kind("people"): "person"
        case .kind("groups"): "person.2"
        case .kind("rooms"): "square.stack.3d.up"
        case .kind("channels"): "megaphone"
        case .kind("bots"): "gearshape.2"
        case .kind("secret"): "lock"
        case .kind, .chat: "bubble.left"
        case .account: "person.crop.circle"
        case .group: "person.3"
        case .domain: "globe"
        }
    }

    var tint: Color {
        switch self {
        case .kind, .chat: Color(.systemBlue)
        case .account: Color(.systemGray)
        case .group: Color(.systemIndigo)
        case .domain: Color(.systemTeal)
        }
    }
}
