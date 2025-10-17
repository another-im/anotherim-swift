import SwiftUI
import another_xmpp_swift

// 1) при открытии экрана коллекция отображалась снизу
// 2) при скролле вверх остается на том же положении
// 3) когда отправляешь сообщение скролл к нему
// 4) вернуть стрелочку для скролла в начало истории
// 5) скрытие клавиатуры по тапу/скроллу
// 6) поднятие коллекции при появлении клавиатуры

final class ConversationCollectionViewController<Row: View>: UIViewController, UIScrollViewDelegate {
    private let collectionView: ConversationCollectionView<Row>

    init(
        messages: [Message],
        makeRow: @escaping (Message) -> Row,
        onTopReached: @escaping () -> Void,
        onBottomReached: @escaping () -> Void
    ) {
        self.collectionView = ConversationCollectionView<Row>(
            makeRow: makeRow,
            onTopReached: onTopReached,
            onBottomReached: onBottomReached
        )
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    // MARK: - Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()

        view.addSubview(collectionView)
        collectionView.translatesAutoresizingMaskIntoConstraints = false

        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])

        NotificationCenter.default.addObserver(self, selector: #selector(keyboardWillShow), name: UIResponder.keyboardWillShowNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardWillHide), name: UIResponder.keyboardWillHideNotification, object: nil)
    }

    @objc func keyboardWillShow(notification: NSNotification) {
        guard let keyboardSize = (notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue
        else { return }

        // collectionView.contentOffset = .init(x: 0, y: collectionView.contentOffset.y + keyboardHeight)
    }

    @objc func keyboardWillHide(notification: NSNotification) {
        // collectionView.contentOffset = .init(x: 0, y: collectionView.contentOffset.y)
    }

    // MARK: - Update

    func apply(messages newMessages: [Message]) {
        collectionView.apply(messages: newMessages)
        print("check apply")
    }
}
