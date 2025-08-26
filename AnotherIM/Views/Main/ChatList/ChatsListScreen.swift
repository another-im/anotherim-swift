import SwiftUI

struct ChatsListScreen: View {
    @Environment(\.router) var router
    // @EnvironmentObject var store: AppStore

    var body: some View {
        // Content
        VStack(spacing: 0) {
            // Chats list
            // if !clientsStore.actualChats.isEmpty {
            //     List {
            //         ForEach(elements.indices, id: \.self) { index in
            //             let element = elements[index]
            //             if let chat = element as? Chat {
            //                 ChatsRow(chat: chat)
            //             } else if let account = element as? String {
            //                 SharedSectionTitle(text: account)
            //             }
            //         }
            //     }
            //     .listStyle(.plain)
            //     .background(Color.Material.Background.light)
            // } else {
            Rectangle()
                .foregroundStyle(.clear)
            Spacer()
            // }
        }
        .navigationTitle(L10n.ChatsList.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(
                    action: {
                        print("\nButton action not implemented\n")
                        // TODO: remove navigation, it was used for test
                        router.showScreen(.push) { _ in
                            SettingsScreen()
                        }
                    }, label: {
                        Image(systemName: "square.and.pencil")
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .font(.head2semibold)
                            .frame(width: 20, height: 20)
                            .foregroundStyle(Color.Material.Elements.active)
                            .padding(12)
                    })
            }
        }
        .toolbarBackground(Color.Material.Background.dark, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .background(Color.Material.Background.light)
    }

    // private var elements: [Any] {
    //     if clientsStore.clients.filter({ $0.credentials.isActive }).count == 1 {
    //         return clientsStore.actualChats
    //     } else {
    //         var result: [Any] = []
    //         for chat in clientsStore.actualChats {
    //             if result.isEmpty {
    //                 result.append(chat.account)
    //             } else if let last = result.last as? Chat, last.account != chat.account {
    //                 result.append(chat.account)
    //             }
    //             result.append(chat)
    //         }
    //         return result
    //     }
    // }
}

private struct ChatsRow: View {
    @Environment(\.router) var router
    // @EnvironmentObject var store: AppStore

    // var chat: Chat

    var body: some View {
        Text("fixme")
        // SharedListRow(iconType: .charCircle(chat.participant), text: chat.participant, controlType: .none)
        //     .onTapGesture {
        //         Task {
        //             router.showModal {
        //                 LoadingScreen()
        //             }
        //             defer {
        //                 router.dismissModal()
        //             }
        //
        //             // do {
        //             //     try? await clientsStore.addRosterForNewChatIfNeeded(chat)
        //             //     let (messages, attachments, settings) = try await clientsStore.conversationStores(for: chat)
        //             //     router.showScreen(.push) { _ in
        //             //         ConversationScreen(messagesStore: messages, attachments: attachments, settings: settings)
        //             //             .navigationBarHidden(true)
        //             //     }
        //             // } catch {
        //             //     router.showAlert(
        //             //         .alert,
        //             //         title: L10n.Global.Error.title,
        //             //         subtitle: L10n.Conversation.startError
        //             //     ) {
        //             //         Button(L10n.Global.ok, role: .cancel) {}
        //             //     }
        //             // }
        //         }
        //     }
    }
}
