import another_xmpp_swift
import Combine
import Foundation
import SwiftUI

struct ConversationScreen: View {
    @Environment(\.router) var router

    @State private var autoScroll = true
    @State private var firstIsVisible = true

    @State private var scrolledMessageID: String?
    @State private var messages: [Message] = []
    @State private var conversation: Conversation?

    var body: some View {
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
                        // router.showScreen(.push) { _ in
                        //     ConversationSettingsScreen()
                        //         .environmentObject(settings)
                        //         .navigationBarHidden(true)
                        // }
                    }
                )
            )

            // Msg list
            if !messages.isEmpty {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(messages) { message in
                                Text(message.body ?? "")
                                // ConversationMessageRow(message: message)
                                //     .id(message.id)
                                //     .flip()
                                //     .onAppear {
                                //         if message.id == messages.first?.id {
                                //             firstIsVisible = true
                                //             autoScroll = true
                                //         }
                                //         scrolledMessageID = message.id
                                //         messagesStore.scrolledMessage(message.id)
                                //     }
                                //     .onDisappear {
                                //         if message.id == messages.first?.id {
                                //             firstIsVisible = false
                                //             autoScroll = false
                                //         }
                                //     }
                            }
                        }
                    }
                    .flip()
                    .scrollDismissesKeyboard(.immediately)
                    .onChange(of: autoScroll) { new in
                        if new, !firstIsVisible {
                            withAnimation {
                                proxy.scrollTo(messages.first?.id, anchor: .top)
                            }
                        }
                    }
                }
                .onTapGesture {
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                }
            } else {
                Spacer()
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
                                    .foregroundStyle(Color.Material.Elements.active)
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
        .background(
            Color.Material.Background.light
                .ignoresSafeArea()
        )
        .safeAreaInset(edge: .bottom, spacing: 0) {
            ConversationTextInput(autoScroll: $autoScroll)
        }
        .task {
            for await state in await appStore.stateStream() {
                messages = state.conversation.messages
                conversation = state.conversation.conversation
            }
        }
    }

    private func centerText() -> String {
        var text = L10n.Conversation.title
        if let name = conversation?.participantName, !name.isEmpty {
            text = name
        } else if let jid = conversation?.participantName {
            text = jid
        }
        return String(text.prefix(15))
    }
}
