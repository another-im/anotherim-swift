import SwiftUI

/// The workspace in front and the title's menu of them (style guide 4в13).
extension ChatsListScreen {
    var activeWorkspace: ChatWorkspace {
        viewModel.workspaces.first { $0.id == viewModel.activeWorkspaceID } ?? .everything
    }

    var workspaceMenu: [KitMenuEntry] {
        ChatListWorkspaceMenu.entries(
            workspaces: viewModel.workspaces,
            activeID: viewModel.activeWorkspaceID,
            counts: viewModel.workspaceUnreadCounts,
            onSelect: { id in
                swipedRow = nil
                viewModel.selectWorkspace(id)
            },
            onNew: { workspaceEditor = ChatWorkspaceEditing(model: viewModel.workspaceEditor(for: nil)) },
            onEdit: { workspaceEditor = ChatWorkspaceEditing(model: viewModel.workspaceEditor(for: $0)) }
        )
    }
}

/// the workspace editor's sheet, one model a presentation
struct ChatWorkspaceEditing: Identifiable {
    let id = UUID()
    let model: ChatWorkspaceEditorModel
}
