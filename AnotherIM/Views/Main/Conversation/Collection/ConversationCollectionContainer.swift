import SwiftUI

struct ConversationCollectionContainer: UIViewControllerRepresentable {
    @Binding var inputHeight: CGFloat

    @Binding var needScrollToBottom: (() -> Void)?

    func makeUIViewController(context _: Context) -> ConversationCollectionViewController {
        let viewController = ConversationCollectionViewController(
            needScrollToBottom: $needScrollToBottom
        )
        return viewController
    }

    func updateUIViewController(_ viewController: ConversationCollectionViewController, context _: Context) {
        viewController.inputHeight = inputHeight
    }
}
