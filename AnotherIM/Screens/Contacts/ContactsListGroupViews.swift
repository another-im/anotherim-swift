import SwiftUI

// The roster groups in Contacts (web's `views/contacts-sheet.ts`): a
// section heading that folds its rows away and counts them, with Rename
// group… and Delete group… in its menu, and a contact's Add to group…,
// Move to group… and Remove from group in the row's long-press menu. The
// writes are ContactsListViewModel's (`changeGroups`, `renameGroup`,
// `deleteGroup`); the sections are ContactGroups'.

/// What a contact row's menu needs to put the contact in a group.
struct ContactGroupMenu {
    /// What a New group… is for: beside their groups, or in place of them.
    enum NewGroupMode: Equatable {
        case add
        case move
    }

    /// Every group of the account.
    let groups: [String]
    /// The contact's groups.
    let current: [String]
    /// The group of the section the row is drawn in; `nil` under No group.
    let section: String?
    let onChange: (ContactGroups.Change) -> Void
    let onNewGroup: (NewGroupMode) -> Void
}

extension ContactsListRow {
    @ViewBuilder var groupContextMenu: some View {
        if let groupMenu {
            let current = ContactGroups.normalized(groupMenu.current)
            Menu {
                ForEach(groupMenu.groups.filter { !current.contains($0) }, id: \.self) { group in
                    Button(group) { groupMenu.onChange(.add(group)) }
                }
                Divider()
                Button(String(localized: "Contacts.groups.new", defaultValue: "New group…"), systemImage: "plus") {
                    groupMenu.onNewGroup(.add)
                }
            } label: {
                Label(String(localized: "Contacts.groups.addTo", defaultValue: "Add to group…"), systemImage: "folder.badge.plus")
            }

            if !current.isEmpty {
                Menu {
                    ForEach(groupMenu.groups.filter { [$0] != current }, id: \.self) { group in
                        Button(group) { groupMenu.onChange(.move(group)) }
                    }
                    Divider()
                    Button(String(localized: "Contacts.groups.new", defaultValue: "New group…"), systemImage: "plus") {
                        groupMenu.onNewGroup(.move)
                    }
                } label: {
                    Label(String(localized: "Contacts.groups.moveTo", defaultValue: "Move to group…"), systemImage: "folder")
                }
            }

            if let section = groupMenu.section {
                Button(
                    String(localized: "Contacts.groups.removeFrom", defaultValue: "Remove from group"),
                    systemImage: "folder.badge.minus"
                ) {
                    groupMenu.onChange(.remove(section))
                }
            }
        }
    }
}

/// A group's heading: the chevron and the name fold the rows away, the
/// count says how many there are, and a named group's menu renames or
/// deletes it. No group has no menu.
struct ContactGroupHeader: View {
    let title: String
    let count: Int
    let folded: Bool
    /// While searching every section is open, as the search found it.
    let canFold: Bool
    let isGroup: Bool
    let onToggle: () -> Void
    let onRename: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: SharedStyle.Space.x4) {
            Button(action: onToggle) {
                HStack(spacing: SharedStyle.Space.x4) {
                    Image(systemName: "chevron.down")
                        .font(SharedStyle.Fonts.caption.weight(.semibold))
                        .rotationEffect(.degrees(folded ? -90 : 0))
                        .opacity(canFold ? 1 : 0.4)
                    Text(title)
                        .font(SharedStyle.Fonts.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Text(verbatim: "\(count)")
                        .font(SharedStyle.Fonts.caption2)
                        .padding(SharedStyle.Label.badge)
                        .background(Capsule().fill(SharedStyle.Colors.Shape.lightBorder))
                }
                .foregroundStyle(SharedStyle.Colors.Text.sub)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!canFold)
            .accessibilityValue(folded
                ? String(localized: "Contacts.groups.folded", defaultValue: "Folded")
                : String(localized: "Contacts.groups.unfolded", defaultValue: "Open"))

            Spacer()

            if isGroup {
                Menu {
                    Button(String(localized: "Contacts.groups.rename", defaultValue: "Rename group…"), systemImage: "pencil", action: onRename)
                    Button(String(localized: "Contacts.groups.delete", defaultValue: "Delete group…"), systemImage: "trash", role: .destructive, action: onDelete)
                } label: {
                    Image(systemName: "ellipsis")
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                        .frame(width: 32, height: 28)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(String(localized: "Contacts.groups.more", defaultValue: "Group actions"))
            }
        }
        .padding(.leading, SharedStyle.Space.x16)
        .padding(.trailing, SharedStyle.Space.x8)
        .padding(.top, SharedStyle.Space.x16)
        .padding(.bottom, SharedStyle.Space.x4)
        .frame(maxWidth: .infinity)
        .background(SharedStyle.Colors.Background.light)
    }
}

/// A name asked for in an alert: New group… or Rename group….
enum ContactGroupPrompt: Identifiable, Equatable {
    case newGroup(owner: BareJID, jid: BareJID, mode: ContactGroupMenu.NewGroupMode)
    case rename(owner: BareJID, group: String)

    var id: String {
        switch self {
        case .newGroup(let owner, let jid, let mode):
            "new \(owner.rawValue) \(jid.rawValue) \(mode)"

        case .rename(let owner, let group):
            "rename \(owner.rawValue) \(group)"
        }
    }

    var title: String {
        switch self {
        case .newGroup:
            String(localized: "Contacts.groups.newTitle", defaultValue: "New group")

        case .rename:
            String(localized: "Contacts.groups.renameTitle", defaultValue: "Rename group")
        }
    }

    var confirm: String {
        switch self {
        case .newGroup:
            String(localized: "Contacts.groups.create", defaultValue: "Create")

        case .rename:
            String(localized: "Contacts.groups.save", defaultValue: "Save")
        }
    }

    /// What the field starts with.
    var initialName: String {
        switch self {
        case .newGroup:
            ""

        case .rename(_, let group):
            group
        }
    }
}
