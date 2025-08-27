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
    @State private var lastReportedVisibleEdges: (min: MessagesPage.Key?, max: MessagesPage.Key?)?
    @State private var debounceTask: Task<Void, Never>?
    @State private var inflightBeforeKey: MessagesPage.Key?
    @State private var inflightAfterKey: MessagesPage.Key?
    @State private var lastLoadedBeforeKey: MessagesPage.Key?
    @State private var lastLoadedAfterKey: MessagesPage.Key?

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
                        guard let minKey = keys.min(), let maxKey = keys.max() else { return }
                        guard let conversation else { return }

                        // update messagesStore about visible range (for sticking)
                        debounceTask?.cancel()
                        debounceTask = Task {
                            try? await Task.sleep(nanoseconds: 80_000_000)
                            if lastReportedVisibleEdges?.min != minKey || lastReportedVisibleEdges?.max != maxKey {
                                lastReportedVisibleEdges = (min: minKey, max: maxKey)
                                await appStore.send(.conversation(.setVisibleRange(
                                    dialog: conversation.participantJid,
                                    range: .init(minKey: minKey, maxKey: maxKey)
                                )))
                            }
                        }

                        // change page
                        Task { @MainActor in
                            // before (up)
                            if page.hasBefore, inflightBeforeKey == nil, page.messages.first?.pageKey == minKey {
                                guard lastLoadedBeforeKey != minKey else { return }
                                inflightBeforeKey = minKey
                                await appStore.send(
                                    .conversation(
                                        .fetchMessagesPage(
                                            conversationId: conversation.id,
                                            query: .before(id: minKey, limit: Const.messagesPageSize)
                                        )
                                    )
                                )
                                lastLoadedBeforeKey = minKey
                                inflightBeforeKey = nil
                            }

                            // after (down)
                            if page.hasAfter, inflightAfterKey == nil, page.messages.last?.pageKey == maxKey {
                                guard lastLoadedAfterKey != maxKey else { return }
                                inflightAfterKey = maxKey
                                await appStore.send(
                                    .conversation(
                                        .fetchMessagesPage(
                                            conversationId: conversation.id,
                                            query: .after(id: maxKey, limit: Const.messagesPageSize)
                                        )
                                    )
                                )
                                lastLoadedAfterKey = maxKey
                                inflightAfterKey = nil
                            }
                        }

                        // // load more if needed
                        // if page.messages.first?.pageKey == minKey, page.hasBefore {
                        //     Task {
                        //         await appStore.send(.conversation(.fetchMessagesPage(
                        //             conversationId: conversation.id,
                        //             query: .before(id: minKey, limit: Const.messagesPageSize)
                        //         )))
                        //     }
                        // }
                        // if page.messages.last?.pageKey == maxKey, page.hasAfter {
                        //     Task {
                        //         await appStore.send(.conversation(.fetchMessagesPage(
                        //             conversationId: conversation.id,
                        //             query: .after(id: maxKey, limit: Const.messagesPageSize)
                        //         )))
                        //     }
                        // }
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
