import SwiftUI
import another_xmpp_swift

enum ConversationScreenKind {
    case chat
    case preview
}

struct ConversationCollectionContainer<Row: View>: UIViewControllerRepresentable {
    @Binding var statusItemState: ConversationScreen.StatusItemState
    var messages: [Message]
    var makeRow: (Message) -> Row
    let screenKind: ConversationScreenKind

    var onTopReached: () -> Void
    var onBottomReached: () -> Void

    public init(
        statusItemState: Binding<ConversationScreen.StatusItemState>,
        messages: [Message],
        screenKind: ConversationScreenKind = .chat,
        @ViewBuilder makeRow: @escaping (Message) -> Row,
        onTopReached: @escaping () -> Void = {},
        onBottomReached: @escaping () -> Void = {}
    ) {
        self._statusItemState = statusItemState
        self.messages = messages
        self.screenKind = screenKind
        self.makeRow = makeRow
        self.onTopReached = onTopReached
        self.onBottomReached = onBottomReached
    }

    public func makeUIViewController(context: Context) -> ConversationCollectionViewController<Row> {
        let viewController = ConversationCollectionViewController<Row>(
            statusItemState: $statusItemState,
            makeRow: makeRow,
            screenKind: screenKind
        )
        viewController.onTopReached = onTopReached
        viewController.onBottomReached = onBottomReached
        return viewController
    }

    public func updateUIViewController(_ viewController: ConversationCollectionViewController<Row>, context: Context) {
        viewController.apply(messages: messages)
    }
}

final class ConversationCollectionViewController<Row: View>: UIViewController, UICollectionViewDelegate {
    typealias MessageID = Message.ID

    @Binding var statusItemState: ConversationScreen.StatusItemState {
        didSet {
            guard let statusItem = collectionView.supplementaryView(forElementKind: ConversationScreen.StatusItemState.kind, at: IndexPath(row: 0, section: 0)) as? UICollectionViewCell else { return }
            configureStatusItemView(for: statusItem)
        }
    }
    let makeRow: (Message) -> Row
    let screenKind: ConversationScreenKind

    var onTopReached: (() -> Void)?
    var onBottomReached: (() -> Void)?

    private(set) var messages: [Message] = []

    private lazy var dataSource = makeDataSource()

    private enum MessageSection: Hashable {
        case main
    }

    private let collectionView: UICollectionView = {
        let layoutSize = NSCollectionLayoutSize(
            widthDimension: .fractionalWidth(1),
            heightDimension: .estimated(44)
        )
        let item = NSCollectionLayoutItem(layoutSize: layoutSize)
        let group = NSCollectionLayoutGroup.vertical(
            layoutSize: layoutSize,
            repeatingSubitem: item,
            count: 1
        )

        let statusItemSize = NSCollectionLayoutSize(
            widthDimension: .fractionalWidth(1),
            heightDimension: .estimated(100)
        )
        let statusItem = NSCollectionLayoutBoundarySupplementaryItem(
            layoutSize: statusItemSize,
            elementKind: ConversationScreen.StatusItemState.kind,
            alignment: .bottom
        )

        let section = NSCollectionLayoutSection(group: group)
        section.boundarySupplementaryItems = [statusItem]

        let layout = UICollectionViewCompositionalLayout(section: section)

        let collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.backgroundColor = .clear
        collectionView.keyboardDismissMode = .onDrag
        collectionView.alwaysBounceVertical = true
        collectionView.contentInsetAdjustmentBehavior = .always
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.transform = CGAffineTransform(scaleX: 1, y: -1)

        return collectionView
    }()

    init(
        statusItemState: Binding<ConversationScreen.StatusItemState>,
        makeRow: @escaping (Message) -> Row,
        screenKind: ConversationScreenKind
    ) {
        self._statusItemState = statusItemState
        self.makeRow = makeRow
        self.screenKind = screenKind
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()

        view.addSubview(collectionView)
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor, constant: screenKind == .chat ? 32 : 0),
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
                makeRow(item)
                    .scaleEffect(x: 1, y: -1)
                    .fixedSize(horizontal: false, vertical: true)
            }
            cell.contentConfiguration = hosting
        }

        let statusItemRegistration = UICollectionView.SupplementaryRegistration<UICollectionViewCell>(
            elementKind: ConversationScreen.StatusItemState.kind
        ) { [weak self] cell, _, _ in
            guard let self else { return }
            configureStatusItemView(for: cell)
        }

        let collectionDataSource = UICollectionViewDiffableDataSource<MessageSection, MessageID>(
            collectionView: collectionView
        ) { collectionView, indexPath, itemIdentifier in
            collectionView.dequeueConfiguredReusableCell(using: registration, for: indexPath, item: itemIdentifier)
        }

        collectionDataSource.supplementaryViewProvider = { collectionView, kind, indexPath in
            guard kind == ConversationScreen.StatusItemState.kind else { return nil }
            return collectionView.dequeueConfiguredReusableSupplementary(
                using: statusItemRegistration,
                for: indexPath
            )
        }

        return collectionDataSource
    }

    private func configureStatusItemView(for cell: UICollectionViewCell) {
        let content = Group {
            switch statusItemState {
            case .hidden:
                EmptyView()

            case .loading:
                VStack {
                    Spacer()
                        .frame(minHeight: 60)

                    ProgressView()
                        .padding(.vertical, UIConstants.defaultPadding)
                }

            case .end:
                VStack {
                    Spacer()
                        .frame(minHeight: 60)
                }
            }
        }
        .scaleEffect(x: 1, y: -1)

        cell.contentConfiguration = UIHostingConfiguration(content: { content })
    }

    func apply(messages newMessages: [Message]) {
        guard messages != newMessages else {
            Task { @MainActor in statusItemState = .end }
            return
        }
        self.messages = newMessages

        var snapshot = NSDiffableDataSourceSnapshot<MessageSection, MessageID>()
        snapshot.appendSections([.main])
        snapshot.appendItems(newMessages.map(\.id), toSection: .main)
        dataSource.apply(snapshot, animatingDifferences: false)

        Task { @MainActor in statusItemState = .hidden }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        if scrollView.scrolledToTop {
            onBottomReached?()
        }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        guard statusItemState != .loading, !scrollView.scrolledToTop else { return }
        statusItemState = .loading
        onTopReached?()
    }
}

private extension UIScrollView {
    var scrolledToTop: Bool {
        let topEdge = 0 - contentInset.top
        return contentOffset.y <= topEdge
    }

    var scrolledToBottom: Bool {
        let bottomEdge = contentSize.height + contentInset.bottom - bounds.height
        return contentOffset.y >= bottomEdge
    }
}
