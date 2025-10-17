import SwiftUI
import another_xmpp_swift

// 1) при открытии экрана коллекция отображалась снизу
// 2) при скролле вверх остается на том же положении
// 3) когда отправляешь сообщение скролл к нему
// 4) вернуть стрелочку для скролла в начало истории
// 5) скрытие клавиатуры по тапу/скроллу
// 6) поднятие коллекции при появлении клавиатуры

final class ConversationCollectionViewController<Row: View>: UIViewController, UICollectionViewDelegate {
    typealias MessageID = Message.ID

    private(set) var messages: [Message] = []
    let makeRow: (Message) -> Row

    var onTopReached: (() -> Void)?
    var onBottomReached: (() -> Void)?

    private lazy var dataSource = makeDataSource()

    private enum MessageSection: Hashable {
        case day(Date)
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

        let headerSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(36))
        let header = NSCollectionLayoutBoundarySupplementaryItem(
            layoutSize: headerSize,
            elementKind: UICollectionView.elementKindSectionHeader,
            alignment: .top
        )
        header.pinToVisibleBounds = true

        let section = NSCollectionLayoutSection(group: group)
        section.boundarySupplementaryItems = [header]

        let layout = UICollectionViewCompositionalLayout(section: section)

        let collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.backgroundColor = .clear
        collectionView.keyboardDismissMode = .interactive
        collectionView.alwaysBounceVertical = true
        collectionView.contentInsetAdjustmentBehavior = .always
        collectionView.contentAlignmentPoint = .init(x: 0, y: 1)
        collectionView.contentInset.bottom = 60 // высота инпута!
        collectionView.verticalScrollIndicatorInsets.bottom = 60

        return collectionView
    }()

    init(
        makeRow: @escaping (Message) -> Row
    ) {
        self.makeRow = makeRow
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

        collectionView.delegate = self
        collectionView.dataSource = dataSource

        NotificationCenter.default.addObserver(self, selector: #selector(keyboardWillShow), name: UIResponder.keyboardWillShowNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardWillHide), name: UIResponder.keyboardWillHideNotification, object: nil)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()

        print("check \(#function)")
    }

    @objc func keyboardWillShow(notification: NSNotification) {
        guard let keyboardSize = (notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue
        else { return }

        // collectionView.contentOffset = .init(x: 0, y: collectionView.contentOffset.y + keyboardHeight)
    }

    @objc func keyboardWillHide(notification: NSNotification) {
        // collectionView.contentOffset = .init(x: 0, y: collectionView.contentOffset.y)
    }

    // MARK: - Content

    private func makeDataSource() -> UICollectionViewDiffableDataSource<MessageSection, MessageID> {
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
            let section = dataSource.snapshot().sectionIdentifiers[indexPath.section]
            switch section {
            case .day(let date):
                view.contentConfiguration = UIHostingConfiguration {
                    ConversationSectionHeaderView(date: date)
                }
            }
        }

        let collectionDataSource = UICollectionViewDiffableDataSource<MessageSection, MessageID>(
            collectionView: collectionView
        ) { collectionView, indexPath, itemIdentifier in
            collectionView.dequeueConfiguredReusableCell(using: cellRegistration, for: indexPath, item: itemIdentifier)
        }

        collectionDataSource.supplementaryViewProvider = { collectionView, kind, indexPath in
            guard kind == UICollectionView.elementKindSectionHeader else { return nil }
            return collectionView.dequeueConfiguredReusableSupplementary(
                using: sectionHeaderRegistration,
                for: indexPath
            )
        }

        return collectionDataSource
    }

    func apply(messages newMessages: [Message]) {
        guard messages != newMessages else {
            return
        }
        self.messages = newMessages

        let beforeHeight = collectionView.collectionViewLayout.collectionViewContentSize.height
        let oldOffsetY = collectionView.contentOffset.y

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

        dataSource.apply(snapshot, animatingDifferences: false) { [weak self] in
            guard let self else { return }
            let afterHeight = self.collectionView.collectionViewLayout.collectionViewContentSize.height
            let delta = afterHeight - beforeHeight
            // вызывать апдейт здесь или где-то еще?
            collectionView.performBatchUpdates(nil) { _ in
                print("check perform")
                if self.messages.count <= Const.messagesLimitSize {
                    self.collectionView.scrollToItem(at: IndexPath(item: self.collectionView.numberOfItems(inSection: self.collectionView.numberOfSections - 1) - 1, section: self.collectionView.numberOfSections - 1), at: .bottom, animated: false)
                } else {
                    self.collectionView.setContentOffset(.init(x: 0, y: oldOffsetY + delta), animated: false)
                }
            }
        }
    }

    // MARK: - Scroll triggers

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        if scrollView.scrolledToBottom {
            onBottomReached?()
        }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        // guard statusItemState != .loading, !scrollView.scrolledToBottom else { return }
        // statusItemState = .loading
        // нужно знать что коллекция не находится в состоянии загрузки, и эта штука дергается при дрыге вниз тоже
         onTopReached?()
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
