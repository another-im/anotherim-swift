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
    
    @State private var currentUserJid: String?
    
    @State private var showAttachmentsSelector = false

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
                    emptyChatView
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
                            .fill(.ultraThinMaterial)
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
        .safeAreaInset(edge: .top, spacing: 0) {
            let globalOff = !UserData.General.Security.encryptionEnabled
            let chatUnsecured = conversation.map { conversation in
                UserData.Chats.List.unsecuredChats[userJid]?.contains(conversation.participantJid) == true
            } ?? false

            if globalOff || chatUnsecured {
                EncryptionWarningView()
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            ConversationTextInput(autoJump: $autoJump, showAttachmentsView: $showAttachmentsSelector)
        }
        .navigationBarBackButtonHidden()
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                SharedNavBarButton(
                    image: Image(systemName: "chevron.left")
                ) {
                    router.dismissScreen()
                    Task {
                        await appStore.send(.conversation(.clearCurrent))
                    }
                }
            }

            ToolbarItem(placement: .principal) {
                VStack(spacing: 2) {
                    Text(conversation?.participantName ?? conversation?.participantJid ?? L10n.Conversation.title)
                        .font(.title2semibold)
                        .foregroundStyle(Color.Material.Text.main)
                        .lineLimit(1)

                    Text(L10n.Conversation.LastSeen.recently)
                        .font(.body3)
                        .foregroundStyle(Color.Material.Text.sub)
                }
            }

            ToolbarItem(placement: .topBarTrailing) {
                SharedAvatarView(
                    iconType: .charCircle(conversation?.participantJid ?? ""),
                    iconSize: .small
                )
                .onTapGesture {
                    router.showScreen(.push) { _ in
                        ConversationSettingsScreen()
                    }
                }
            }
        }
        .toolbarBackground(.ultraThinMaterial, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .sheet(isPresented: $showAttachmentsSelector) {
            // swiftlint:disable indentation_width
            if let conversationId = conversation?.id,
                  let currentUserJid = self.currentUserJid {
                AttachmentPickerSheet(conversationId: conversationId, currentUserJid: currentUserJid)
                    .presentationDetents([.fraction(2/3)])
                    .ignoresSafeArea(.container, edges: .bottom)
            }
            // swiftlint:enable indentation_width
        }
        .onDisappear {
            Task {
                await appStore.send(.conversation(.clearCurrent))
            }
        }
        .task {
            for await state in await appStore.stateStream() {
                currentUserJid = state.accounts.list.filter { $0.isSelected }.first?.bareJidStr
                conversation = state.conversation.current
                if page != state.conversation.messagesPage {
                    page = state.conversation.messagesPage
                }
                userJid = state.accounts.list.first(where: \.isSelected)?.bareJidStr ?? ""
            }
        }
    }

    private var emptyChatView: some View {
        ContentUnavailableView {
            Label(L10n.Conversation.Empty.title, systemImage: "eyes")
        } description: {
            Text(L10n.Conversation.Empty.subtitle)
        }
    }
}

private struct EncryptionWarningView: View {
    var body: some View {
        HStack {
            Spacer()

            HStack(spacing: UIConstants.defaultSpacing) {
                Image(systemName: "key.slash.fill")
                    .frame(width: 24, height: 24, alignment: .center)

                Text(L10n.Security.EncryptionEnabled.warning)
            }
            .font(.body2semibold)
            .foregroundStyle(Color.Material.Text.primaryButton)

            Spacer()
        }
        .padding(UIConstants.defaultSpacing)
        .background(Color.Rainbow.red800)
    }
}
