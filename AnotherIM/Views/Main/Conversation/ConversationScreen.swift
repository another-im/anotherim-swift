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

    @State private var firstIsVisible = true
    @State private var autoJump = false

    @State private var conversation: Conversation?
    @State private var page: another_xmpp_swift.MessagesPage.Page = .blank

    var body: some View {
        // Content
        VStack(spacing: 0) {
            // Msg list
            Group {
                let messages = page.messages.reversed()
                if !messages.isEmpty {
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(spacing: 0) {
                                ForEach(messages) { message in
                                    ConversationMessageRow(message: message)
                                        .id(message.id)
                                        .flip()
                                        .preference(key: VisibleMessageKeyPreference.self, value: [message.pageKey])
                                }
                            }
                        }
                        .flip()
                        .scrollDismissesKeyboard(.immediately)
                        .onChange(of: autoJump) { _, new in
                            if new {
                                autoJump = false
                                withAnimation {
                                    proxy.scrollTo(messages.first?.id, anchor: .top)
                                }
                            }
                        }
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
                        firstIsVisible = maxKey == page.messages.last?.pageKey
                    }
                } else {
                    Spacer()
                }
            }
            .onTapGesture {
                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if !firstIsVisible {
                Button {
                    autoJump = true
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
        .background(
            Color.Material.Background.light
                .ignoresSafeArea()
        )
        .safeAreaInset(edge: .bottom, spacing: 0) {
            ConversationTextInput(autoJump: $autoJump)
        }
        .navigationBarBackButtonHidden()
        .navigationTitle(conversation?.participantName ?? conversation?.participantJid ?? L10n.Conversation.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                SharedNavBarButton(
                    image: Image(systemName: "chevron.left")
                ) {
                    router.dismissScreen()
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                SharedAvatarView(
                    iconType: .charCircle(conversation?.participantJid ?? ""),
                    iconSize: .chat
                )
            }
        }
        .toolbarBackground(Color.Material.Background.dark, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .onAppear {
            isTabBarHidden.wrappedValue = true
        }
        .onDisappear {
            Task {
                await appStore.send(.conversation(.clearCurrent))
            }
        }
        .task {
            for await state in await appStore.stateStream() {
                conversation = state.conversation.current
                if page != state.conversation.messagesPage {
                    page = state.conversation.messagesPage
                }
            }
        }
    }
}
