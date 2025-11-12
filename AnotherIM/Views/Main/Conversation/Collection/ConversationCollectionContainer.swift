import SwiftUI

struct ConversationCollectionContainer: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> ConversationCollectionViewController {
        let viewController = ConversationCollectionViewController()
        return viewController
    }

    func updateUIViewController(_ viewController: ConversationCollectionViewController, context: Context) {}
}
