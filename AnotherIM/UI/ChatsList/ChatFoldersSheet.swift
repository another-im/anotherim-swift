import SwiftUI

/// The folders' sheets over the chat list: every folder, or one made or changed.
enum ChatFolderSheet: Identifiable {
    case list
    case editor(ChatListFolder?)

    var id: String {
        switch self {
        case .list: "list"
        case .editor(let folder): "editor." + (folder?.id ?? "")
        }
    }

    @MainActor @ViewBuilder
    func screen(_ viewModel: ChatsListViewModel) -> some View {
        switch self {
        case .list: ChatFoldersList(viewModel: viewModel)
        case .editor(let folder): ChatFolderEditor(viewModel: viewModel, folder: folder)
        }
    }
}

/// The menu of the Chats tab held in the tab bar: the strip's folders with the strip's counts, the open one ticked, then
/// the way to their list; and a folder's own, held in the strip or the rail.
enum ChatFolderMenu {
    static func entries(
        _ folders: [ChatListFolder], active: String, unread: (ChatListFolder) -> Int,
        onSelect: @escaping (String) -> Void, onEdit: @escaping () -> Void
    ) -> [KitMenuEntry] {
        folders.map { folder in
            .item(KitMenuItem(id: "folder." + folder.id, title: folder.title, isChecked: folder.id == active, unread: unread(folder)) { onSelect(folder.id) })
        } + [.separator("folders"), editItem(onEdit)]
    }

    /// any folder is split by account or not, an own one is changed or deleted, a built-in one leads to the list of them
    @MainActor
    static func entries(
        of folder: ChatListFolder, in viewModel: ChatsListViewModel,
        onSheet: @escaping (ChatFolderSheet) -> Void, onDelete: @escaping (ChatListFolder) -> Void
    ) -> [KitMenuEntry] {
        let split = viewModel.canSplitFolders ? [splitItem(folder, in: viewModel), .separator("folder.split")] : []
        guard !folder.builtin else { return split + [editItem { onSheet(.list) }] }
        return split + [
            .item(KitMenuItem(id: "folder.edit", title: String(localized: "Folder.menu.edit", defaultValue: "Edit folder…"), systemImage: "pencil") {
                onSheet(.editor(folder))
            }),
            .separator("folder.delete"),
            .item(KitMenuItem(
                id: "folder.delete",
                title: String(localized: "Folder.menu.delete", defaultValue: "Delete folder…"),
                systemImage: "trash",
                role: .destructive
            ) { onDelete(folder) })
        ]
    }

    @MainActor
    private static func splitItem(_ folder: ChatListFolder, in viewModel: ChatsListViewModel) -> KitMenuEntry {
        .item(KitMenuItem(
            id: "folder.split",
            title: String(localized: "Folder.menu.split", defaultValue: "Split by account"),
            subtitle: String(localized: "Folder.menu.split.note", defaultValue: "A section for each account"),
            isChecked: folder.isSplit
        ) {
            Task { await viewModel.setSplit(folder, !folder.isSplit) }
        })
    }

    static var editTitle: String {
        String(localized: "Folder.menu.list", defaultValue: "Edit folders…")
    }

    private static func editItem(_ action: @escaping () -> Void) -> KitMenuEntry {
        .item(KitMenuItem(id: "folders.edit", title: editTitle, systemImage: "folder", action: action))
    }
}

/// The user's folders in the strip's order: a row opens one, New folder… makes one; Edit puts them in order and
/// deletes. A sheet over the chat list, or the settings' page.
struct ChatFoldersList: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var viewModel: ChatsListViewModel
    private let isPage: Bool
    @State private var editMode: EditMode
    @State private var editor: ChatFolderSheet?
    @State private var deletedFolder: ChatListFolder?
    @State private var errorMessage: String?

    init(viewModel: ChatsListViewModel, isPage: Bool = false, isEditing: Bool = false) {
        self.viewModel = viewModel
        self.isPage = isPage
        _editMode = State(initialValue: isEditing ? .active : .inactive)
    }

    var body: some View {
        Group {
            if isPage {
                form.settingsPage(SettingsPage.folders.title) { editButton }
            } else {
                form
                    .scrollContentBackground(.hidden)
                    .background(Color(.systemGroupedBackground).ignoresSafeArea())
                    .kitSheetBar(SettingsPage.folders.title, close: { dismiss() }, trailing: { editButton })
            }
        }
        .sharedSheet(item: $editor) { $0.screen(viewModel) }
        .folderDeletion($deletedFolder, viewModel: viewModel)
    }

    @ViewBuilder private var editButton: some View {
        if !viewModel.ownFolders.isEmpty {
            KitBarTextButton(
                title: editMode.isEditing ? String(localized: "Folder.done", defaultValue: "Done") : String(localized: "Folder.list.edit", defaultValue: "Edit"),
                isProminent: editMode.isEditing
            ) {
                withAnimation { editMode = editMode.isEditing ? .inactive : .active }
            }
        }
    }

    private var form: some View {
        let folders = viewModel.ownFolders
        return KitForm {
            KitSection(note: String(localized: "Folder.list.note", defaultValue: "Folders are the same on all your devices, their order is this device’s own")) {
                ForEach(folders) { folder in
                    KitNavigationRow {
                        editor = .editor(folder)
                    } label: {
                        KitRow(folder.name, showsChevron: !editMode.isEditing)
                    }
                    .disabled(editMode.isEditing)
                }
                .onMove(perform: move)
                .onDelete { offsets in deletedFolder = offsets.first.map { folders[$0] } }
                KitActionRow(title: String(localized: "Folder.menu.new", defaultValue: "New folder…")) {
                    editor = .editor(nil)
                }
            }
            if let errorMessage {
                Section { KitFormError(text: errorMessage) }
            }
        }
        .environment(\.editMode, $editMode)
    }

    private func move(_ from: IndexSet, _ to: Int) {
        var ids = viewModel.ownFolders.map(\.id)
        ids.move(fromOffsets: from, toOffset: to)
        Task {
            do {
                try await viewModel.orderFolders(ids)
                errorMessage = nil
            } catch {
                errorMessage = XMPPError.from(error).message
            }
        }
    }
}

extension View {
    /// Delete asked first, then done; what went wrong said after.
    func folderDeletion(_ folder: Binding<ChatListFolder?>, viewModel: ChatsListViewModel, onDeleted: @escaping () -> Void = {}) -> some View {
        modifier(ChatFolderDeletion(folder: folder, viewModel: viewModel, onDeleted: onDeleted))
    }
}

private struct ChatFolderDeletion: ViewModifier {
    @Binding var folder: ChatListFolder?
    let viewModel: ChatsListViewModel
    let onDeleted: () -> Void
    @State private var errorMessage: String?

    func body(content: Content) -> some View {
        content
            .alert(
                folder.map { String(localized: "Folder.delete.title", defaultValue: "Delete \($0.name)?") } ?? "",
                isPresented: Binding(get: { folder != nil }, set: { if !$0 { folder = nil } }),
                presenting: folder
            ) { folder in
                Button(String(localized: .globalCancel), role: .cancel) {}
                Button(String(localized: "Folder.delete.confirm", defaultValue: "Delete"), role: .destructive) { delete(folder) }
            } message: { _ in
                Text(String(localized: "Folder.delete.message", defaultValue: "Its chats stay where they are"))
            }
            .alert(
                String(localized: .globalError),
                isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
            ) {
                Button(.globalOk, role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
    }

    private func delete(_ folder: ChatListFolder) {
        Task {
            do {
                try await viewModel.deleteFolder(folder.id)
                onDeleted()
            } catch {
                errorMessage = XMPPError.from(error).message
            }
        }
    }
}
