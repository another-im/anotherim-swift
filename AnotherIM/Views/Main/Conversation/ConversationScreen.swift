import another_xmpp_swift
import Combine
import Foundation
import SwiftUI

struct VisibleMessageKeyPreference: PreferenceKey {
    static let defaultValue: [MessagesPage.Key] = []
    static func reduce(value: inout Value, nextValue: () -> Value) {
        value.append(contentsOf: nextValue())
    }
}

struct ConversationScreen: View {
    @Environment(\.router) var router
    @Environment(\.isTabBarHidden) var isTabBarHidden

    @State private var autoScroll = true
    // @State private var firstIsVisible = true
    // @State private var scrolledMessageID: String?

    @State private var conversation: Conversation?
    @State private var page: another_xmpp_swift.MessagesPage.Page = .blank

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
                centerText: .init(text: conversation?.participantName ?? conversation?.participantJid ?? L10n.Conversation.title),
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
            Group {
                let messages = page.messages.reversed()
                if !messages.isEmpty {
                    ScrollViewReader { _ in
                        ScrollView {
                            LazyVStack(spacing: 0) {
                                ForEach(messages) { message in
                                    ConversationMessageRow(message: message)
                                        .id(message.id)
                                        .flip()
                                        .preference(key: VisibleMessageKeyPreference.self, value: [message.pageKey])
                                    // .onAppear {
                                    //     if message.id == messages.first?.id {
                                    //         firstIsVisible = true
                                    //         autoScroll = true
                                    //     }
                                    //     scrolledMessageID = message.id
                                    //     // messagesStore.scrolledMessage(message.id)
                                    // }
                                    // .onDisappear {
                                    //     if message.id == messages.first?.id {
                                    //         firstIsVisible = false
                                    //         autoScroll = false
                                    //     }
                                    // }
                                }
                            }
                        }
                        .flip()
                        .scrollDismissesKeyboard(.immediately)
                        // .onChange(of: autoScroll) { _, new in
                        //     if new, !firstIsVisible {
                        //         withAnimation {
                        //             proxy.scrollTo(messages.first?.id, anchor: .top)
                        //         }
                        //     }
                        // }
                    }
                    .onPreferenceChange(VisibleMessageKeyPreference.self) { keys in
                        guard let conversation else { return }
                        guard let minKey = keys.min(), let maxKey = keys.max() else { return }
                        Task {
                            await appStore.send(.conversation(.processVisibleRange(
                                conversationId: conversation.participantJid,
                                range: .init(minKey: minKey, maxKey: maxKey)
                            )))
                        }
                    }
                } else {
                    Spacer()
                }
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
        .onAppear {
            isTabBarHidden.wrappedValue = true
        }
        .onDisappear {
            isTabBarHidden.wrappedValue = false
        }
        .task {
            for await state in await appStore.stateStream() {
                conversation = state.conversation.current
                if page != state.conversation.messagesPage {
                    withAnimation {
                        page = state.conversation.messagesPage
                    }
                }
            }
        }
    }
}
