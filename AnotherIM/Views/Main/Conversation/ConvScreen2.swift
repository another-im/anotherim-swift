import another_xmpp_swift
import Combine
import Foundation
import SwiftUI

struct ConvScreen2: View {
    @Environment(\.router) var router

    @State private var conversation: Conversation?
    @State var messages: [Message] = []
    @State private var action: InfiniteViewAction?
    @State private var didInitialScroll = false

    var body: some View {
        // Content
        Group {
            InfiniteList(
                items: messages,
                onLoadMore: { edge in
                    switch edge {
                    case .top:
                        await appStore.send(.conversation(.getMessages(
                            dialogId: conversation?.participantJid ?? "",
                            anchor: messages.first?.anchor,
                            anchorType: .backward
                        )))
                        return false

                    case .bottom:
                        return true

                    default:
                        return false
                    }
                },
                action: $action
            ) { message in
                Text(message.body ?? "test me")
                    .padding(16)
                    .font(.sub2)
            }
            .onChange(of: messages.map(\.id)) { _, ids in
                guard !ids.isEmpty else { return }
                guard !didInitialScroll else { return }

                didInitialScroll = true
                action = .bottom(animated: false)
            }
        }
        .navigationBarBackButtonHidden()
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.ultraThinMaterial, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbar {
            SharedNavBarButton(
                placement: .navigation,
                image: Image(systemName: "chevron.left")
            ) {
                router.dismissScreen()
                Task {
                    await appStore.send(.conversation(.clearCurrent))
                }
            }
        }
        .task {
            for await state in await appStore.stateStream() {
                if let conv = state.conversation.current {
                    conversation = conv
                }
                messages = Array(state.conversation.messages)
            }
        }
    }
}

extension Message: InfiniteListItem {}
