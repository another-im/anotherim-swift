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
            onNew: { editWorkspace(nil) },
            onEdit: { editWorkspace($0) }
        )
    }

    /// the editor for a new workspace (nil) or one to change
    func editWorkspace(_ workspace: ChatWorkspace?) {
        workspaceEditor = ChatWorkspaceEditing(model: viewModel.workspaceEditor(for: workspace))
    }
}

/// the workspace editor's sheet, one model a presentation
struct ChatWorkspaceEditing: Identifiable {
    let id = UUID()
    let model: ChatWorkspaceEditorModel
}
