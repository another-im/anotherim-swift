import SwiftUI
import another_xmpp_swift

struct ConversationCollectionContainer: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> ConversationCollectionViewController {
        let viewController = ConversationCollectionViewController()
        return viewController
    }

    func updateUIViewController(_ viewController: ConversationCollectionViewController, context: Context) {}
}
