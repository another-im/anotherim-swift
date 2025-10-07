import SwiftUI
import another_xmpp_swift

private enum MessageSection: Hashable {
    case main
    case unread
}

struct ConversationCollectionContainer<Row: View>: UIViewControllerRepresentable {
    var messages: [Message]
    var makeRow: (Message) -> Row

    var onTopReached: (() -> Void)?
    var onBottomReached: (() -> Void)?

    public init(
        messages: [Message],
        @ViewBuilder makeRow: @escaping (Message) -> Row
    ) {
        self.messages = messages
        self.makeRow = makeRow
    }

    public func makeUIViewController(context: Context) -> ConversationCollectionViewController<Row> {
        let viewController = ConversationCollectionViewController<Row>(
            makeRow: makeRow
        )
        viewController.onTopReached = onTopReached
        viewController.onBottomReached = onBottomReached
        return viewController
    }

    public func updateUIViewController(_ viewController: ConversationCollectionViewController<Row>, context: Context) {
        viewController.apply(messages: messages)
    }
}

extension ConversationCollectionContainer {
    func onTopReached(_ action: @escaping () -> Void) -> Self {
        var copy = self
        copy.onTopReached = action
        return copy
    }
    func onBottomReached(_ action: @escaping () -> Void) -> Self {
        var copy = self
        copy.onBottomReached = action
        return copy
    }
}

final class ConversationCollectionViewController<Row: View>: UIViewController, UICollectionViewDelegate, UICollectionViewDataSourcePrefetching {
    typealias MessageID = Message.ID

    let makeRow: (Message) -> Row

    var onTopReached: (() -> Void)?
    var onBottomReached: (() -> Void)?

    private(set) var messages: [Message] = []
    private var diffable: UICollectionViewDiffableDataSource<MessageSection, MessageID>?

    private lazy var dataSource = makeDataSource()

    let collectionView: UICollectionView = {
        let item = NSCollectionLayoutItem(
            layoutSize: NSCollectionLayoutSize(
                widthDimension: .fractionalWidth(1),
                heightDimension: .estimated(20)
            )
        )
        let group = NSCollectionLayoutGroup.vertical(
            layoutSize: NSCollectionLayoutSize(
                widthDimension: .fractionalWidth(1),
                heightDimension: .estimated(20)
            ),
            repeatingSubitem: item,
            count: 1
        )
        let section = NSCollectionLayoutSection(group: group)

        let layout = UICollectionViewCompositionalLayout(section: section)

        let collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.backgroundColor = .clear
        collectionView.keyboardDismissMode = .interactive
        collectionView.alwaysBounceVertical = true
        collectionView.contentInsetAdjustmentBehavior = .never
        collectionView.translatesAutoresizingMaskIntoConstraints = false

        collectionView.transform = CGAffineTransform(scaleX: 1, y: -1)
        return collectionView
    }()

    init(
        makeRow: @escaping (Message) -> Row,
    ) {
        self.makeRow = makeRow
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()

        view.addSubview(collectionView)
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])

        collectionView.delegate = self
        collectionView.dataSource = dataSource
    }

    private func makeDataSource() -> UICollectionViewDiffableDataSource<MessageSection, MessageID> {
        let registration = UICollectionView.CellRegistration<UICollectionViewCell, MessageID> { [weak self] cell, _, messageId in
            guard let self, let item = messages.first(where: { $0.id == messageId }) else { return }

            cell.backgroundColor = .clear
            cell.contentView.backgroundColor = .clear
            cell.backgroundConfiguration = UIBackgroundConfiguration.clear()
            cell.selectedBackgroundView = UIView()

            let hosting = UIHostingConfiguration {
                self.makeRow(item)
                    .scaleEffect(x: 1, y: -1)
                    .background(Color.clear)
            }
            cell.contentConfiguration = hosting
        }

        return UICollectionViewDiffableDataSource<MessageSection, MessageID>(
            collectionView: collectionView
        ) { collectionView, indexPath, messageId in
            collectionView.dequeueConfiguredReusableCell(using: registration, for: indexPath, item: messageId)
        }
    }

    func apply(messages newMessages: [Message]) {
        self.messages = newMessages

        var snapshot = dataSource.snapshot()
        if !snapshot.sectionIdentifiers.contains(.main) {
            snapshot.appendSections([.main])
        }
        snapshot.appendItems(newMessages.map(\.id), toSection: .main)
        dataSource.apply(snapshot, animatingDifferences: true)
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        if scrollView.scrolledToBottom {
            onTopReached?()
        } else if scrollView.scrolledToTop {
            onBottomReached?()
        }
    }

    func collectionView(_ collectionView: UICollectionView, prefetchItemsAt indexPaths: [IndexPath]) {
        // kick off avatar/image downloads here
    }

    func scrollToBottom(animated: Bool) {
        guard collectionView.numberOfItems(inSection: 0) > 0 else { return }
        let last = IndexPath(item: 0, section: 0)
        collectionView.scrollToItem(at: last, at: .top, animated: animated)
    }
}

extension UIScrollView {
    var scrolledToTop: Bool {
        let topEdge = 0 - contentInset.top
        return contentOffset.y <= topEdge
    }

    var scrolledToBottom: Bool {
        let bottomEdge = contentSize.height + contentInset.bottom - bounds.height
        return contentOffset.y >= bottomEdge
    }
}
