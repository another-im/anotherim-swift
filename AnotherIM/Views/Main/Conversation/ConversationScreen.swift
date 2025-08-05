import Combine
import Foundation
import SwiftUI

struct ConversationScreen: View {
    @Environment(\.router) var router
    // @EnvironmentObject var store: AppStore
    // var state: ConversationState { store.state.conversationState }

    @State private var autoScroll = true
    @State private var firstIsVisible = true

    @State private var scrolledMessageID: String?

    var body: some View {
        ZStack {
            // Background color
            Color.Material.Background.light
                .ignoresSafeArea()

            // Content
            VStack(spacing: 0) {
                // Header
                SharedNavigationBar(
                    leftButton: .init(
                        image: Image(systemName: "chevron.left"),
                        action: {
                            router.dismissScreen()
                        }
                    ),
                    centerText: .init(text: centerText()),
                    rightButton: .init(
                        image: Image(systemName: "gear"),
                        action: {
                            print("Chat settings here")
                            // router.showScreen(.push) { _ in
                            //     ConversationSettingsScreen()
                            //         .environmentObject(settings)
                            //         .navigationBarHidden(true)
                            // }
                        }
                    )
                )

                // Msg list
                // let messages = state.visibleMessages
                // if !messages.isEmpty {
                //     ScrollViewReader { proxy in
                //         ScrollView {
                //             LazyVStack(spacing: 0) {
                //                 ForEach(messages) { message in
                //                     ConversationMessageRow(message: message)
                //                         .id(message.id)
                //                         .flip()
                //                         .onAppear {
                //                             if message.id == messages.first?.id {
                //                                 firstIsVisible = true
                //                                 autoScroll = true
                //                             }
                //                             scrolledMessageID = message.id
                //                             // messagesStore.scrolledMessage(message.id)
                //                         }
                //                         .onDisappear {
                //                             if message.id == messages.first?.id {
                //                                 firstIsVisible = false
                //                                 autoScroll = false
                //                             }
                //                         }
                //                 }
                //             }
                //         }
                //         .flip()
                //         .scrollDismissesKeyboard(.immediately)
                //         .onChange(of: autoScroll) { new in
                //             if new, !firstIsVisible {
                //                 withAnimation {
                //                     proxy.scrollTo(messages.first?.id, anchor: .top)
                //                 }
                //             }
                //         }
                //     }
                // } else {
                //     Spacer()
                // }
            }
            .onTapGesture {
                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            }

            // Jump to last button
            if !autoScroll {
                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        Button {
                            autoScroll = true
                        } label: {
                            ZStack {
                                Circle()
                                    .fill(Color.Material.Shape.white)
                                Image(systemName: "arrow.down")
                                    .foregroundColor(.Material.Elements.active)
                            }
                            .frame(width: 40, height: 40)
                            .shadow(color: .black.opacity(0.2), radius: 4)
                            .padding(.trailing, 8)
                            .padding(.bottom, 8)
                        }
                    }
                }
            }
        }
        // .environmentObject(messagesStore)
        // .environmentObject(attachments)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            ConversationTextInput(autoScroll: $autoScroll)
            // .environmentObject(messagesStore)
            // .environmentObject(attachments)
            // .environmentObject(settings)
        }
    }

    private func centerText() -> String {
        "fix me"
        // guard let rosterItem = store.state.rosterState.items.first(where: { $0.jid == state.chat.participant }) else {
        //     return L10n.Conversation.title
        // }
        // let name = rosterItem.name ?? rosterItem.jid
        // return name ?? L10n.Conversation.title
    }
}
