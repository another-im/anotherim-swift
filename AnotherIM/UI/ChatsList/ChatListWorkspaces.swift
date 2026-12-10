import SwiftUI

/// A workspace's symbol on its colour, else its name's first letter (style guide 4в13).
struct ChatWorkspaceSquare: View {
    let workspace: ChatWorkspace
    @ScaledMetric(relativeTo: .footnote) private var side: CGFloat = 24

    var body: some View {
        Text(workspace.symbol ?? String(workspace.name.prefix(1)).uppercased())
            .font(SharedStyle.Fonts.footnote.weight(.semibold))
            .foregroundStyle(workspace.tint)
            .frame(width: side, height: side)
            .background(workspace.tint.opacity(0.18), in: RoundedRectangle(cornerRadius: SharedStyle.Space.x6, style: .continuous))
            .accessibilityHidden(true)
    }
}

extension ChatWorkspace {
    /// a menu's line draws words alone: the symbol leads them
    var menuTitle: String {
        guard let symbol, !isEverything else { return title }
        return "\(symbol) \(title)"
    }
}

/// The title's menu: every workspace, the one in front ticked, its count of chats that alert under it; then
/// New workspace… and, for one of the user's own, Edit workspace….
enum ChatListWorkspaceMenu {
    static func entries(
        workspaces: [ChatWorkspace],
        activeID: String,
        counts: [String: Int],
        onSelect: @escaping (String) -> Void,
        onNew: @escaping () -> Void,
        onEdit: @escaping (ChatWorkspace) -> Void
    ) -> [KitMenuEntry] {
        var entries: [KitMenuEntry] = []
        if workspaces.count > 1 {
            entries += workspaces.map { workspace in
                let count = counts[workspace.id] ?? 0
                return .item(KitMenuItem(
                    id: "workspace." + workspace.id,
                    title: workspace.menuTitle,
                    subtitle: count > 0 ? String(count) : nil,
                    isChecked: workspace.id == activeID
                ) { onSelect(workspace.id) })
            }
            entries.append(.separator("workspaces"))
        }
        entries.append(.item(KitMenuItem(
            id: "workspace.new",
            title: String(localized: "Workspace.newMenu", defaultValue: "New workspace…"),
            systemImage: "plus",
            action: onNew
        )))
        if let active = workspaces.first(where: { $0.id == activeID }), !active.isEverything {
            entries.append(.item(KitMenuItem(
                id: "workspace.edit",
                title: String(localized: "Workspace.editMenu", defaultValue: "Edit workspace…"),
                systemImage: "pencil"
            ) { onEdit(active) }))
        }
        return entries
    }
}

/// A workspace made or changed, a form in a sheet: its name, symbol and colour, the kinds of chats, contact
/// groups and accounts it takes, what it leaves out; Delete for one that exists, asked first.
struct ChatWorkspaceEditor: View {
    @StateObject private var model: ChatWorkspaceEditorModel
    @Environment(\.dismiss) private var dismiss
    @State private var isConfirmingDelete = false
    let onSaved: (String) -> Void

    init(model: ChatWorkspaceEditorModel, onSaved: @escaping (String) -> Void) {
        _model = StateObject(wrappedValue: model)
        self.onSaved = onSaved
    }

    var body: some View {
        KitFormSheet(
            title: model.id == nil ? String(localized: "Workspace.new", defaultValue: "New workspace") : model.trimmedName,
            confirmTitle: String(localized: .globalSave),
            canConfirm: !model.trimmedName.isEmpty,
            isWorking: model.isWorking,
            error: model.errorMessage,
            onCancel: { dismiss() },
            onConfirm: save,
            content: { fields }
        )
        .disabled(model.isWorking)
        .confirmationDialog(
            String(localized: "Workspace.deleteTitle", defaultValue: "Delete this workspace?"),
            isPresented: $isConfirmingDelete,
            titleVisibility: .visible
        ) {
            Button(String(localized: "Workspace.delete", defaultValue: "Delete workspace"), role: .destructive) {
                Task {
                    if await model.delete() { dismiss() }
                }
            }
        } message: {
            Text(String(localized: "Workspace.deleteMessage", defaultValue: "Its chats stay in your other workspaces, on all your devices"))
        }
    }

    @ViewBuilder private var fields: some View {
        Section {
            TextField(String(localized: "Workspace.name", defaultValue: "Name"), text: $model.name)
                .font(SharedStyle.Fonts.body)
            TextField(String(localized: "Workspace.symbol", defaultValue: "Symbol, one emoji or letter"), text: $model.symbol)
                .font(SharedStyle.Fonts.body)
            colorRow
        }
        Section(String(localized: "Workspace.kinds", defaultValue: "Kinds of chats")) {
            ForEach(ChatWorkspaceEditorModel.kinds, id: \.self) { kind in
                Toggle(ChatWorkspaceEditorModel.kindTitle(kind), isOn: binding(kind, in: \.kinds))
            }
        }
        if !model.rosterGroups.isEmpty {
            Section(String(localized: "Workspace.groups", defaultValue: "Contact groups")) {
                ForEach(model.rosterGroups, id: \.self) { group in
                    Toggle(group, isOn: binding(group, in: \.groups))
                }
            }
        }
        if model.allAccounts.count > 1 {
            Section(String(localized: "Workspace.accounts", defaultValue: "Accounts")) {
                ForEach(model.allAccounts, id: \.self) { account in
                    Toggle(account, isOn: binding(account, in: \.accounts))
                }
            }
        }
        Section {
            Toggle(String(localized: "Workspace.leaveMuted", defaultValue: "Muted chats"), isOn: $model.leavesMuted)
            Toggle(String(localized: "Workspace.leaveRead", defaultValue: "Read chats"), isOn: $model.leavesRead)
        } header: {
            Text(String(localized: "Workspace.leaveOut", defaultValue: "Leave out"))
        } footer: {
            Text(String(
                localized: "Workspace.rulesNote",
                defaultValue: "With nothing chosen in a section, it takes every chat. A chat shows when it fits every section."
            ))
        }
        if model.id != nil {
            Section {
                Button(String(localized: "Workspace.delete", defaultValue: "Delete workspace"), role: .destructive) {
                    isConfirmingDelete = true
                }
            }
        }
    }

    private var colorRow: some View {
        HStack(spacing: SharedStyle.Space.x8) {
            ForEach(ChatWorkspaceEditorModel.palette, id: \.self) { name in
                let isChosen = model.color == name
                Button {
                    model.color = name
                } label: {
                    Circle()
                        .fill(ChatWorkspace(id: "", name: "", symbol: nil, color: name).tint)
                        .frame(minWidth: SharedStyle.Space.x24, minHeight: SharedStyle.Space.x24)
                        .aspectRatio(1, contentMode: .fit)
                        .overlay {
                            if isChosen {
                                Image(systemName: "checkmark")
                                    .font(SharedStyle.Fonts.caption.weight(.bold))
                                    .foregroundStyle(.white)
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: SharedStyle.Size.hitTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(name)
                .accessibilityAddTraits(isChosen ? .isSelected : [])
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(String(localized: "Workspace.color", defaultValue: "Colour"))
    }

    private func save() {
        Task {
            guard let id = await model.save() else { return }
            onSaved(id)
            dismiss()
        }
    }

    private func binding(_ value: String, in set: ReferenceWritableKeyPath<ChatWorkspaceEditorModel, Set<String>>) -> Binding<Bool> {
        Binding(
            get: { model[keyPath: set].contains(value) },
            set: { isOn in
                if isOn { model[keyPath: set].insert(value) } else { model[keyPath: set].remove(value) }
            }
        )
    }
}
