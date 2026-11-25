import SwiftUI

/// the chat list's title: the workspace in front, its square and name, a menu of the others under it
struct ChatListWorkspaceTitle: View {
    @Environment(\.isWideWindow) private var isWideWindow
    let workspaces: [ChatWorkspace]
    let activeID: String
    let subtitle: String?
    let onSelect: (String) -> Void
    let onNew: () -> Void
    let onEdit: (ChatWorkspace) -> Void

    private var active: ChatWorkspace {
        workspaces.first { $0.id == activeID } ?? .everything
    }

    var body: some View {
        VStack(alignment: isWideWindow ? .leading : .center, spacing: 0) {
            Menu {
                if workspaces.count > 1 {
                    Picker(selection: Binding(get: { activeID }, set: onSelect)) {
                        ForEach(workspaces) { workspace in
                            Text(workspace.menuTitle)
                                .tag(workspace.id)
                        }
                    } label: {
                        EmptyView()
                    }
                    .pickerStyle(.inline)
                }
                Section {
                    Button(String(localized: "Workspace.newMenu", defaultValue: "New workspace…"), systemImage: "plus") {
                        onNew()
                    }
                    if !active.isEverything {
                        Button(String(localized: "Workspace.editMenu", defaultValue: "Edit workspace…"), systemImage: "pencil") {
                            onEdit(active)
                        }
                    }
                }
            } label: {
                title()
            }
            .buttonStyle(.plain)
            if let subtitle {
                Text(subtitle)
                    .font(SharedStyle.Fonts.caption2)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                    .lineLimit(1)
            }
        }
    }

    private func title() -> some View {
        HStack(spacing: SharedStyle.Space.x6) {
            if !active.isEverything {
                ChatWorkspaceSquare(workspace: active)
            }
            Text(active.title)
                .font(isWideWindow ? SharedStyle.Fonts.callout.weight(.semibold) : SharedStyle.Fonts.screenTitle)
                .foregroundStyle(SharedStyle.Colors.Text.main)
                .lineLimit(1)
            Image(systemName: "chevron.down")
                .font(SharedStyle.Fonts.caption.weight(.semibold))
                .foregroundStyle(SharedStyle.Colors.Text.sub)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// a workspace's symbol on its colour, else its name's first letter
struct ChatWorkspaceSquare: View {
    let workspace: ChatWorkspace

    var body: some View {
        let side = SharedStyle.Fonts.element(24)
        Text(workspace.symbol ?? String(workspace.name.prefix(1)).uppercased())
            .font(SharedStyle.Fonts.footnote.weight(.semibold))
            .foregroundStyle(workspace.tint)
            .frame(width: side, height: side)
            .background(workspace.tint.opacity(0.18), in: RoundedRectangle(cornerRadius: SharedStyle.Space.x6))
            .accessibilityHidden(true)
    }
}

extension ChatWorkspace {
    /// a menu row draws text alone: the symbol leads it
    var menuTitle: String {
        guard let symbol, !isEverything else { return title }
        return "\(symbol) \(title)"
    }
}
