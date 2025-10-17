import SwiftUI
import another_xmpp_swift

struct ConversationCollectionContainer<Row: View>: UIViewControllerRepresentable {
    @Binding var statusItemState: ConversationScreen.StatusItemState
    var messages: [Message]
    var makeRow: (Message) -> Row

    var onTopReached: () -> Void
    var onBottomReached: () -> Void

    public init(
        statusItemState: Binding<ConversationScreen.StatusItemState>,
        messages: [Message],
        @ViewBuilder makeRow: @escaping (Message) -> Row,
        onTopReached: @escaping () -> Void = {},
        onBottomReached: @escaping () -> Void = {}
    ) {
        self._statusItemState = statusItemState
        self.messages = messages
        self.makeRow = makeRow
        self.onTopReached = onTopReached
        self.onBottomReached = onBottomReached
    }

    public func makeUIViewController(context: Context) -> ConversationCollectionViewController<Row> {
        let viewController = ConversationCollectionViewController<Row>(
            messages: messages,
            makeRow: makeRow,
            onTopReached: onTopReached,
            onBottomReached: onBottomReached
        )
        return viewController
    }

    public func updateUIViewController(_ viewController: ConversationCollectionViewController<Row>, context: Context) {
        viewController.apply(messages: messages)
    }
}
