import another_xmpp_swift
import SwiftUI

struct ConversationListView: View {
    let groups: [ConversationGroup]
    let conversationId: String?
    var edgeInsets: EdgeInsets = .zero
    var onScrollToBottom: ((@escaping () -> Void) -> Void)?

    @State private var action: InfiniteViewAction?
    @State private var didInitialScroll = false

    var body: some View {
        InfiniteList(
            items: groups,
            edgeInsets: edgeInsets,
            onLoadMore: handleLoadMore,
            action: $action
        ) { group in
            switch group {
            case .messageGroup(_, let conversation, let messages):
                ConversationMessageGroup(
                    conversation: conversation,
                    messages: messages
                )
                .padding(.horizontal, UIConstants.defaultPadding)
                .padding(.vertical, UIConstants.smallPadding)

            case .dateHeader(_, let date):
                ConversationSectionHeaderView(date: date)
            }
        }
        .onChange(of: groups.map(\.id)) { _, ids in
            guard !ids.isEmpty, !didInitialScroll else { return }
            didInitialScroll = true
            action = .bottom(animated: false)
        }
        .onAppear {
            onScrollToBottom?(scrollToBottom)
        }
    }

    func scrollToBottom() {
        action = .bottom(animated: true)
    }

    func handleLoadMore(_ edge: Edge) async -> Bool {
        guard edge == .top else { return true }

        var firstMessageAnchor: MessageAnchor?
        for group in groups {
            if case .messageGroup(_, _, let messages) = group, let anchor = messages.first?.anchor {
                firstMessageAnchor = anchor
                break
            }
        }

        guard let conversationId, let anchor = firstMessageAnchor else { return true }

        await appStore.send(.conversation(.getMessages(
            dialogId: conversationId,
            anchor: anchor,
            anchorType: .backward
        )))

        return false
    }
}
