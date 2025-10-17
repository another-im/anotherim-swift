import SwiftUI
import another_xmpp_swift

final class ConversationCollectionView<Row: View>: UICollectionView, UICollectionViewDelegate {
    private typealias MessageID = Message.ID
    private typealias DataSource = UICollectionViewDiffableDataSource<MessageSection, MessageID>

    private enum MessageSection: Hashable {
        case day(Date)
    }

    private lazy var collectionDataSource: DataSource = makeDataSource()

    private(set) var messages: [Message] = []
    private let makeRow: (Message) -> Row
    private var onTopReached: () -> Void
    private var onBottomReached: () -> Void

    // MARK: - Initialization

    init(
        makeRow: @escaping (Message) -> Row,
        onTopReached: @escaping () -> Void,
        onBottomReached: @escaping () -> Void
    ) {
        self.makeRow = makeRow
        self.onTopReached = onTopReached
        self.onBottomReached = onBottomReached

        super.init(frame: .zero, collectionViewLayout: .init())

        collectionViewLayout = createLayout()
        setup()
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - Layout

    private func createLayout() -> UICollectionViewCompositionalLayout {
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

        let headerSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(36))
        let header = NSCollectionLayoutBoundarySupplementaryItem(
            layoutSize: headerSize,
            elementKind: UICollectionView.elementKindSectionHeader,
            alignment: .top
        )
        header.pinToVisibleBounds = true

        let section = NSCollectionLayoutSection(group: group)
        section.boundarySupplementaryItems = [header]

        return UICollectionViewCompositionalLayout(section: section)
    }

    // MARK: - Setup

    private func setup() {
        backgroundColor = .clear
        keyboardDismissMode = .interactive
        alwaysBounceVertical = true
        contentInsetAdjustmentBehavior = .always
        contentAlignmentPoint = .init(x: 0, y: 1)

        contentInset.bottom = 60 // высота инпута!
        verticalScrollIndicatorInsets.bottom = 60

        dataSource = collectionDataSource
        delegate = self
    }

    // MARK: - Data Source

    private func makeDataSource() -> DataSource {
        let cellRegistration = UICollectionView.CellRegistration<UICollectionViewCell, MessageID> { [weak self] cell, _, messageId in
            guard let self, let item = messages.first(where: { $0.id == messageId }) else { return }

            cell.backgroundColor = .clear
            cell.contentView.backgroundColor = .clear
            cell.backgroundConfiguration = UIBackgroundConfiguration.clear()
            cell.selectedBackgroundView = UIView()

            let hosting = UIHostingConfiguration {
                makeRow(item)
            }
            cell.contentConfiguration = hosting
        }

        let sectionHeaderRegistration = UICollectionView.SupplementaryRegistration<UICollectionViewCell>(
            elementKind: UICollectionView.elementKindSectionHeader
        ) { [weak self] view, _, indexPath in
            guard let self else { return }
            let section = collectionDataSource.snapshot().sectionIdentifiers[indexPath.section]
            switch section {
            case .day(let date):
                view.contentConfiguration = UIHostingConfiguration {
                    ConversationSectionHeaderView(date: date)
                }
            }
        }

        let diffableDataSource = DataSource(
            collectionView: self
        ) { collectionView, indexPath, itemIdentifier in
            collectionView.dequeueConfiguredReusableCell(using: cellRegistration, for: indexPath, item: itemIdentifier)
        }

        diffableDataSource.supplementaryViewProvider = { collectionView, kind, indexPath in
            guard kind == UICollectionView.elementKindSectionHeader else { return nil }
            return collectionView.dequeueConfiguredReusableSupplementary(
                using: sectionHeaderRegistration,
                for: indexPath
            )
        }

        return diffableDataSource
    }

    func apply(messages newMessages: [Message]) {
        guard messages != newMessages else {
            return
        }
        self.messages = newMessages

        let beforeHeight = collectionViewLayout.collectionViewContentSize.height
        let oldOffsetY = contentOffset.y

        let calendar = Calendar.current
        let grouped: [(day: Date, items: [Message])] = Dictionary(grouping: newMessages) {
            calendar.startOfDay(for: $0.dt)
        }
        .map { ($0.key, $0.value) }
        .sorted { $0.day < $1.day }

        var snapshot = NSDiffableDataSourceSnapshot<MessageSection, MessageID>()
        for (day, items) in grouped {
            let section = MessageSection.day(day)
            snapshot.appendSections([section])
            snapshot.appendItems(items.map(\.id), toSection: section)
        }

        print("check: snapshot \(snapshot.numberOfItems)")

        collectionDataSource.applySnapshotUsingReloadData(snapshot) { [weak self] in
            guard let self else { return }
            print("check height \(collectionViewLayout.collectionViewContentSize.height)")
            let afterHeight = self.collectionViewLayout.collectionViewContentSize.height
            let delta = afterHeight - beforeHeight
            if self.messages.count <= Const.messagesLimitSize {
                self.scrollToItem(at: IndexPath(item: self.numberOfItems(inSection: self.numberOfSections - 1) - 1, section: self.numberOfSections - 1), at: .bottom, animated: false)
            } else {
                self.setContentOffset(.init(x: 0, y: oldOffsetY + delta), animated: false)
            }
        }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        guard !scrolledToBottom else { return }
        onTopReached()
    }
}

// MARK: - UIScrollView extensions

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
