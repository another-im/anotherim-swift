import SwiftUI

struct ConversationCollectionContainer: UIViewControllerRepresentable {
    @Binding var didInitialRender: Bool
    @Binding var inputHeight: CGFloat
    @Binding var needScrollToBottom: (() -> Void)?

    func makeUIViewController(context _: Context) -> ConversationCollectionViewController {
        let viewController = ConversationCollectionViewController(
            needScrollToBottom: $needScrollToBottom
        )
        viewController.onInitialRender = { didInitialRender = true }

        return viewController
    }

    func updateUIViewController(_ viewController: ConversationCollectionViewController, context _: Context) {
        viewController.inputHeight = inputHeight
    }
}
