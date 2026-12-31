import SwiftUI

/// The wide window's rail: the chat list's folders, an icon over a name, in the order of the phone's strip and with its
/// counts and menus. One picked brings the chats up; the open one picked again sends its list to the top
/// (style guide 4в2). At the foot, the way to the folders' list.
struct MainRail: View {
    @Binding var selectedTab: MainTab
    let chats: ChatsListViewModel
    /// left free at the top for the Mac's traffic lights
    var topRoom: CGFloat = 0

    /// watched one by one: a row landing in the list redraws nothing here
    @State private var folders = ChatListFolder.builtIn
    @State private var activeFolder = ChatListFolder.allID
    @State private var unread: [String: Int] = [:]
    @State private var sheet: ChatFolderSheet?
    @State private var deletedFolder: ChatListFolder?

    var body: some View {
        VStack(spacing: 0) {
            items
            editButton
        }
        .padding(.top, topRoom)
        .background(SharedStyle.Colors.Background.light)
        .kitTextCap()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(SettingsPage.folders.title)
        .onReceive(chats.$folders.removeDuplicates()) { folders = $0 }
        .onReceive(chats.$activeFolderID.removeDuplicates()) { activeFolder = $0 }
        .onReceive(chats.$folderUnreadCounts.removeDuplicates()) { unread = $0 }
        .sharedSheet(item: $sheet) { $0.screen(chats) }
        .folderDeletion($deletedFolder, viewModel: chats)
    }

    private var items: some View {
        ScrollViewReader { reader in
            ScrollView(showsIndicators: false) {
                VStack(spacing: SharedStyle.Space.x4) {
                    ForEach(folders) { folder in
                        item(folder)
                            .id(folder.id)
                    }
                }
                .padding(.vertical, SharedStyle.Space.x16)
                .padding(.horizontal, SharedStyle.Space.x4)
            }
            .scrollBounceBehavior(.basedOnSize)
            .onChange(of: activeFolder) { _, id in
                withAnimation(SharedStyle.Motion.bar) { reader.scrollTo(id) }
            }
        }
    }

    private var editButton: some View {
        Button { sheet = .list } label: {
            MainItemFace(
                icon: Text(Image(systemName: "slider.horizontal.3")),
                title: String(localized: "Folder.list.edit", defaultValue: "Edit"), badge: 0, isSelected: false
            )
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(ChatFolderMenu.editTitle)
        .accessibilityLabel(ChatFolderMenu.editTitle)
        .padding(.horizontal, SharedStyle.Space.x4)
        .padding(.top, SharedStyle.Space.x4)
        .padding(.bottom, SharedStyle.Space.x16)
    }

    func pick(_ id: String) {
        if selectedTab == .chats, chats.activeFolderID == id {
            chats.folderTopRequests += 1
        } else {
            selectedTab = .chats
            chats.openFolder(id)
        }
    }

    private func item(_ folder: ChatListFolder) -> some View {
        let isSelected = selectedTab == .chats && folder.id == activeFolder
        let count = folder.unread(in: unread)
        return Button { pick(folder.id) } label: {
            MainItemFace(icon: folder.icon.text, title: folder.title, badge: count, badgeOverlaps: true, titleLines: 2, isSelected: isSelected)
                .frame(maxWidth: .infinity)
                .background {
                    if isSelected {
                        RoundedRectangle(cornerRadius: SharedStyle.Radius.x12, style: .continuous)
                            .fill(SharedStyle.Colors.Elements.active.opacity(0.12))
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(folder.title)
        .accessibilityLabel(folder.title)
        .accessibilityValue(count > 0 ? String(localized: "ChatsList.folder.unreadCount", defaultValue: "\(count) unread") : "")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .kitHoldMenu(staysPut: true) {
            ChatFolderMenu.entries(of: folder, in: chats, onSheet: { sheet = $0 }, onDelete: { deletedFolder = $0 })
        }
    }
}
