import another_xmpp
import SwiftfulRouting
import SwiftUI

struct ChatsListScreen: View {
    @EnvironmentObject private var env: AppEnvironment
    @Environment(\.router) private var router
    @StateObject private var viewModel: ChatsListViewModel

    init(viewModel: ChatsListViewModel) {
        _viewModel = StateObject(wrappedValue: viewModel)
    }

    var body: some View {
        // Content
        VStack(spacing: 0) {
            List {
                if !viewModel.chats.isEmpty {
                    ForEach(viewModel.chats.keys.sorted(), id: \.self) { jid in
                        if viewModel.chats.keys.count > 1 {
                            SharedSectionTitle(text: "tete")
                        }
                        ForEach(viewModel.chats[jid] ?? []) { chat in
                            ConversationsRow(
                                owner: jid,
                                chat: chat,
                                userJid: chat.title ?? "wut?!"
                            ) {
                                print("no action here")
                                // refresh.toggle()
                            }
                        }
                    }

                    // ForEach(viewModel.chats.values.flatMap { $0 }) { chat in
                    //     ConversationsRow(
                    //         owner: chat.source,
                    //         chat: chat,
                    //         userJid: chat.title ?? "wut?!"
                    //     ) {
                    //         print("no action here")
                    //         // refresh.toggle()
                    //     }
                    // }
                    //
                    //
                    // Section {
                    //     switch selectedTab {
                    //     // Chats list
                    //     case .chats:
                    //         ForEach(sortedConversations, id: \.self) { conv in
                    //             ConversationsRow(
                    //                 conversation: conv,
                    //                 userJid: userJid
                    //             ) {
                    //                 refresh.toggle()
                    //             }
                    //         }
                    //
                    //     // Group Invites
                    //     case .invites:
                    //         GroupInvitesListView(
                    //             invites: invites,
                    //             onAcceptedInviteAction: { roomJid in
                    //                 selectedTab = .chats
                    //                 Task {
                    //                     await appStore.send(.conversationsList(.makeAndOpenGroupConversation(with: roomJid)))
                    //                 }
                    //                 router.showScreen(.push) { _ in
                    //                     ConversationScreen()
                    //                 }
                    //             }
                    //         )
                    //     }
                    // } header: {
                    //     if showGroupInvites {
                    //         ConversationListHeaderView(
                    //             selectedTab: $selectedTab
                    //         )
                    //         .textCase(nil)
                    //         .padding(.top, -UIConstants.defaultPadding)
                    //     }
                    // }
                }
            }
            // .id(refresh)
            .listStyle(.plain)
            .headerProminence(.increased)
            .background(Color.Material.Background.light)
            // .overlay {
            //     if conversations.isEmpty {
            //         ContentUnavailableView {
            //             Label(L10n.ChatList.Empty.title, systemImage: "bubble.left.and.bubble.right")
            //         } description: {
            //             Text(L10n.ChatList.Empty.subtitle)
            //         }
            //     }
            // }
        }
        .navigationTitle(L10n.ChatsList.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // // Temporary log button disabled while chat list is being rebuilt
            // SharedNavBarButton(
            //     placement: .topBarLeading,
            //     image: Image(systemName: "doc.text")
            // ) {
            //     router.showScreen(.push) { _ in
            //         LogActionsScreen()
            //     }
            // }

            SharedNavBarButton(
                placement: .topBarTrailing,
                image: Image(systemName: "person.2.badge.plus.fill")
            ) {
                router.showScreen(
                    .sheet,
                    onDismiss: {
                        // guard let roomJid = pendingConfiguredRoomJid else { return }
                        //
                        // pendingConfiguredRoomJid = nil
                        //
                        // Task {
                        //     await appStore.send(.conversationsList(.makeAndOpenGroupConversation(with: roomJid)))
                        // }
                        // router.showScreen(.push) { _ in
                        //     ConversationScreen()
                        // }
                    },
                    destination: { _ in
                        // GroupCreatingScreen { roomJid in
                        //     pendingConfiguredRoomJid = roomJid
                        // }
                    }
                )
            }
        }
        .toolbarBackground(Material.ultraThin, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .task {
            await viewModel.start()
        }
        .onDisappear {
            viewModel.stop()
        }
        // .task {
        //     await appStore.send(.conversationsList(.fetch))
        //     for await state in await appStore.stateStream() {
        //         conversations = state.conversationsList.list
        //         userJid = state.accounts.list.first(where: \.isSelected)?.bareJidStr ?? ""
        //         invites = state.receivedMucInvites
        //         showGroupInvites = !state.receivedMucInvites.isEmpty
        //
        //         if selectedTab == .invites, invites.isEmpty {
        //             selectedTab = .chats
        //         }
        //     }
        // }
        // .onAppear {
        //     refresh.toggle()
        // }
    }
}

private struct ConversationsRow: View {
    @EnvironmentObject private var env: AppEnvironment
    @Environment(\.router) var router

    let owner: BareJID
    let chat: another_xmpp.ChatSummary
    let userJid: String
    var onChanged: () -> Void

    @State private var isPinned: Bool
    @State private var isMuted: Bool
    @State private var isUnsecured: Bool
    @State private var isOn: Bool = false

    @State private var needShowPinAlert: Bool = false

    init(
        owner: BareJID,
        chat: another_xmpp.ChatSummary,
        userJid: String,
        onChanged: @escaping () -> Void
    ) {
        self.owner = owner
        self.chat = chat
        self.userJid = userJid
        self.onChanged = onChanged

        // isPinned = UserData.Chats.List.pinnedChats[userJid]?.contains(conversation.id) ?? false
        // isMuted = UserData.Chats.List.mutedChats[userJid]?.contains(conversation.id) ?? false
        // isUnsecured = UserData.Chats.List.unsecuredChats[userJid]?.contains(conversation.id) ?? false
        isPinned = false
        isMuted = false
        isUnsecured = false
    }

    var body: some View {
        SharedChatRow(
            // iconType: .charCircle(chat.participantJid),
            iconType: .charCircle("Chat"),
            // senderName: conversation.participantName ?? conversation.participantJid,
            senderName: "Vasily",
            lastMessageText: chat.lastMessage?.body ?? "no messages yet",
            // lastMessageDateString: conversation.lastMessageDt.chatListDateString(),
            lastMessageDateString: "01.01.1999",
            isPinned: $isPinned,
            isMuted: $isMuted,
            isUnsecured: $isUnsecured
        )
        .contextMenu(
            menuItems: {
                Section {
                    Button(L10n.ChatsList.Actions.sendMessage, systemImage: "message") {
                        openChat()
                    }
                }

                Section {
                    Button {
                        setPin(!isPinned)
                    } label: {
                        if isPinned {
                            Label(L10n.ChatsList.Actions.unpin, systemImage: "pin.slash")
                        } else {
                            Label(L10n.ChatsList.Actions.pin, systemImage: "pin")
                        }
                    }

                    Button {
                        setMuted(!isMuted)
                    } label: {
                        if isMuted {
                            Label(L10n.ChatsList.Actions.unmute, systemImage: "bell.slash")
                        } else {
                            Label(L10n.ChatsList.Actions.mute, systemImage: "bell")
                        }
                    }

                    Button(role: .destructive) {} label: {
                        Label(L10n.ChatsList.Actions.delete, systemImage: "trash")
                    }
                }
            }
            // preview: {
            //     ConversationPreviewScreen()
            //         .frame(width: 400, height: 400)
            //         .task(id: conversation.id) {
            //             await appStore.send(.conversationsList(.openConversation(id: conversation.id)))
            //         }
            // }
        )
        .onTapGesture {
            openChat()
        }
        // .onChange(of: needShowPinAlert) { _, newValue in
        //     guard newValue else { return }
        //     router.showBasicAlert(text: L10n.ChatsList.Alert.pinWarning)
        //     needShowPinAlert = false
        // }
    }

    private func openChat() {
        router.showScreen(.push) { _ in
            ChatScreen(
                viewModel: .init(
                    appEnv: env,
                    owner: owner,
                    chat: chat
                )
            )
        }
    }

    private func setPin(_ pin: Bool) {
        print(pin)
        // var map = UserData.Chats.List.pinnedChats
        // var set = map[userJid] ?? []
        //
        // if set.contains(conversation.id) {
        //     set.remove(conversation.id)
        // } else {
        //     guard Const.pinnedChatsLimit > set.count else {
        //         needShowPinAlert = true
        //         return
        //     }
        //
        //     set.insert(conversation.id)
        // }
        //
        // router.showStatusToast(
        //     .normal(
        //         iconName: pin ? "pin" : "pin.slash",
        //         title: pin ? L10n.ChatsList.Toast.pinned : L10n.ChatsList.Toast.unpinned
        //     )
        // )
        //
        // map[userJid] = set
        // UserData.Chats.List.pinnedChats = map
        //
        // isPinned = pin
        // onChanged()
    }

    private func setMuted(_ mute: Bool) {
        print(mute)
        // var map = UserData.Chats.List.mutedChats
        // var set = map[userJid] ?? []
        //
        // if set.contains(conversation.id) {
        //     set.remove(conversation.id)
        // } else {
        //     set.insert(conversation.id)
        // }
        //
        // map[userJid] = set
        // UserData.Chats.List.mutedChats = map
        //
        // isMuted = mute
        // onChanged()
    }
}

// struct ChatsListScreen: View {
//     @Environment(\.router) var router
//
//     @State private var conversations: [another_xmpp_swift.Conversation] = []
//     @State private var userJid: String = ""
//
//     @State private var refresh = false
//
//     @State private var showGroupInvites: Bool = false
//     @State private var invites: [MUCInvitation] = []
//     @State private var pendingConfiguredRoomJid: String?
//
//     private var sortedConversations: [another_xmpp_swift.Conversation] {
//         let pinnedSet = UserData.Chats.List.pinnedChats[userJid] ?? []
//
//         let pinned = conversations
//             .filter { pinnedSet.contains($0.id) }
//             .sorted { $0.lastMessageDt > $1.lastMessageDt }
//
//         let regular = conversations
//             .filter { !pinnedSet.contains($0.id) }
//             .sorted { $0.lastMessageDt > $1.lastMessageDt }
//
//         return pinned + regular
//     }
//
//     @State private var selectedTab: ConversationListTab = .chats
//
//     var body: some View {
//         // Content
//         VStack(spacing: 0) {
//             List {
//                 if !conversations.isEmpty {
//                     Section {
//                         switch selectedTab {
//                         // Chats list
//                         case .chats:
//                             ForEach(sortedConversations, id: \.self) { conv in
//                                 ConversationsRow(
//                                     conversation: conv,
//                                     userJid: userJid
//                                 ) {
//                                     refresh.toggle()
//                                 }
//                             }
//
//                         // Group Invites
//                         case .invites:
//                             GroupInvitesListView(
//                                 invites: invites,
//                                 onAcceptedInviteAction: { roomJid in
//                                     selectedTab = .chats
//                                     Task {
//                                         await appStore.send(.conversationsList(.makeAndOpenGroupConversation(with: roomJid)))
//                                     }
//                                     router.showScreen(.push) { _ in
//                                         ConversationScreen()
//                                     }
//                                 }
//                             )
//                         }
//                     } header: {
//                         if showGroupInvites {
//                             ConversationListHeaderView(
//                                 selectedTab: $selectedTab
//                             )
//                             .textCase(nil)
//                             .padding(.top, -UIConstants.defaultPadding)
//                         }
//                     }
//                 }
//             }
//             .id(refresh)
//             .listStyle(.plain)
//             .headerProminence(.increased)
//             .background(Color.Material.Background.light)
//             .overlay {
//                 if conversations.isEmpty {
//                     ContentUnavailableView {
//                         Label(L10n.ChatList.Empty.title, systemImage: "bubble.left.and.bubble.right")
//                     } description: {
//                         Text(L10n.ChatList.Empty.subtitle)
//                     }
//                 }
//             }
//         }
//         .navigationTitle(L10n.ChatsList.title)
//         .navigationBarTitleDisplayMode(.inline)
//         .toolbar {
//             // Temporary log button disabled while chat list is being rebuilt
//             SharedNavBarButton(
//                 placement: .topBarLeading,
//                 image: Image(systemName: "doc.text")
//             ) {
//                 router.showScreen(.push) { _ in
//                     LogActionsScreen()
//                 }
//             }
//
//             SharedNavBarButton(
//                 placement: .topBarTrailing,
//                 image: Image(systemName: "person.2.badge.plus.fill")
//             ) {
//                 pendingConfiguredRoomJid = nil
//
//                 router.showScreen(
//                     .sheet,
//                     onDismiss: {
//                         guard let roomJid = pendingConfiguredRoomJid else { return }
//
//                         pendingConfiguredRoomJid = nil
//
//                         Task {
//                             await appStore.send(.conversationsList(.makeAndOpenGroupConversation(with: roomJid)))
//                         }
//                         router.showScreen(.push) { _ in
//                             ConversationScreen()
//                         }
//                     },
//                     destination: { _ in
//                         GroupCreatingScreen { roomJid in
//                             pendingConfiguredRoomJid = roomJid
//                         }
//                     }
//                 )
//             }
//         }
//         .toolbarBackground(Material.ultraThin, for: .navigationBar)
//         .toolbarBackground(.visible, for: .navigationBar)
//         .task {
//             await appStore.send(.conversationsList(.fetch))
//             for await state in await appStore.stateStream() {
//                 conversations = state.conversationsList.list
//                 userJid = state.accounts.list.first(where: \.isSelected)?.bareJidStr ?? ""
//                 invites = state.receivedMucInvites
//                 showGroupInvites = !state.receivedMucInvites.isEmpty
//
//                 if selectedTab == .invites, invites.isEmpty {
//                     selectedTab = .chats
//                 }
//             }
//         }
//         .onAppear {
//             refresh.toggle()
//         }
//     }
// }
//
// private struct ConversationsRow: View {
//     @Environment(\.router) var router
//
//     let conversation: another_xmpp_swift.Conversation
//     let userJid: String
//     var onChanged: () -> Void
//
//     @State private var isPinned: Bool
//     @State private var isMuted: Bool
//     @State private var isUnsecured: Bool
//     @State private var isOn: Bool = false
//
//     @State private var needShowPinAlert: Bool = false
//
//     init(
//         conversation: another_xmpp_swift.Conversation,
//         userJid: String,
//         onChanged: @escaping () -> Void
//     ) {
//         self.conversation = conversation
//         self.userJid = userJid
//         self.onChanged = onChanged
//         isPinned = UserData.Chats.List.pinnedChats[userJid]?.contains(conversation.id) ?? false
//         isMuted = UserData.Chats.List.mutedChats[userJid]?.contains(conversation.id) ?? false
//         isUnsecured = UserData.Chats.List.unsecuredChats[userJid]?.contains(conversation.id) ?? false
//     }
//
//     var body: some View {
//         SharedChatRow(
//             iconType: .charCircle(conversation.participantJid),
//             senderName: conversation.participantName ?? conversation.participantJid,
//             lastMessageText: conversation.lastMessageBody,
//             lastMessageDateString: conversation.lastMessageDt.chatListDateString(),
//             isPinned: $isPinned,
//             isMuted: $isMuted,
//             isUnsecured: $isUnsecured
//         )
//         .contextMenu(menuItems: {
//             Section {
//                 Button(L10n.Contacts.sendMessage, systemImage: "message") {
//                     Task {
//                         await appStore.send(.conversationsList(.openConversation(id: conversation.id)))
//                     }
//                     router.showScreen(.push) { _ in
//                         ConversationScreen()
//                     }
//                 }
//             }
//
//             Section {
//                 Button {
//                     setPin(!isPinned)
//                 } label: {
//                     if isPinned {
//                         Label(L10n.ChatsList.Actions.unpin, systemImage: "pin.slash")
//                     } else {
//                         Label(L10n.ChatsList.Actions.pin, systemImage: "pin")
//                     }
//                 }
//
//                 Button {
//                     setMuted(!isMuted)
//                 } label: {
//                     if isMuted {
//                         Label(L10n.ChatsList.Actions.unmute, systemImage: "bell.slash")
//                     } else {
//                         Label(L10n.ChatsList.Actions.mute, systemImage: "bell")
//                     }
//                 }
//
//                 Button(role: .destructive) {} label: {
//                     Label(L10n.ChatsList.Actions.delete, systemImage: "trash")
//                 }
//             }
//         }, preview: {
//             ConversationPreviewScreen()
//                 .frame(width: 400, height: 400)
//                 .task(id: conversation.id) {
//                     await appStore.send(.conversationsList(.openConversation(id: conversation.id)))
//                 }
//         })
//         .onTapGesture {
//             Task {
//                 await appStore.send(.conversationsList(.openConversation(id: conversation.id)))
//             }
//             router.showScreen(.push) { _ in
//                 ConversationScreen()
//             }
//         }
//         .onChange(of: needShowPinAlert) { _, newValue in
//             guard newValue else { return }
//             router.showBasicAlert(text: L10n.ChatsList.Alert.pinWarning)
//             needShowPinAlert = false
//         }
//     }
//
//     private func setPin(_ pin: Bool) {
//         var map = UserData.Chats.List.pinnedChats
//         var set = map[userJid] ?? []
//
//         if set.contains(conversation.id) {
//             set.remove(conversation.id)
//         } else {
//             guard Const.pinnedChatsLimit > set.count else {
//                 needShowPinAlert = true
//                 return
//             }
//
//             set.insert(conversation.id)
//         }
//
//         router.showStatusToast(
//             .normal(
//                 iconName: pin ? "pin" : "pin.slash",
//                 title: pin ? L10n.ChatsList.Toast.pinned : L10n.ChatsList.Toast.unpinned
//             )
//         )
//
//         map[userJid] = set
//         UserData.Chats.List.pinnedChats = map
//
//         isPinned = pin
//         onChanged()
//     }
//
//     private func setMuted(_ mute: Bool) {
//         var map = UserData.Chats.List.mutedChats
//         var set = map[userJid] ?? []
//
//         if set.contains(conversation.id) {
//             set.remove(conversation.id)
//         } else {
//             set.insert(conversation.id)
//         }
//
//         map[userJid] = set
//         UserData.Chats.List.mutedChats = map
//
//         isMuted = mute
//         onChanged()
//     }
// }
