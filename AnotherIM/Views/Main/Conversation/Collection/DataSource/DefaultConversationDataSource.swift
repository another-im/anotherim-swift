import SwiftUI
import another_xmpp_swift

typealias MessageCollectionCell = ContainerCollectionViewCell<MessageContainerView<ConversationMessageRow>>
typealias DateMessageHeaderCell = ContainerCollectionViewCell<UIView>

final class DefaultConversationDataSource: NSObject, ConversationCollectionDataSource {
    private let swipeNotifier: SwipeNotifier

    var sections: [ConversationSection] = [] {
        didSet {
            oldSections = oldValue
        }
    }

    private var oldSections: [ConversationSection] = []

    init(
        swipeNotifier: SwipeNotifier
    ) {
        self.swipeNotifier = swipeNotifier
    }

    func prepare(with collectionView: UICollectionView) {
        collectionView.register(MessageCollectionCell.self, forCellWithReuseIdentifier: MessageCollectionCell.reuseIdentifier)
        collectionView.register(DateMessageHeaderCell.self, forCellWithReuseIdentifier: DateMessageHeaderCell.reuseIdentifier)
    }

    private func createMessageCell(
        collectionView: UICollectionView,
        indexPath: IndexPath,
        message: Message
    ) -> UICollectionViewCell {
        guard let cell = collectionView.dequeueReusableCell(withReuseIdentifier: MessageCollectionCell.reuseIdentifier, for: indexPath) as? MessageCollectionCell
        else {
            return UICollectionViewCell()
        }

        let messageView = ConversationMessageRow(message: message)
        cell.customView.configure(with: messageView)
        setupSwipeHandling(cell.customView)

        return cell
    }

    private func createDateHeader(
        collectionView: UICollectionView,
        indexPath: IndexPath,
        date: Date
    ) -> UICollectionViewCell {
        guard let cell = collectionView.dequeueReusableCell(withReuseIdentifier: DateMessageHeaderCell.reuseIdentifier, for: indexPath) as? DateMessageHeaderCell
        else {
            return UICollectionViewCell()
        }

        let dateHeader = ConversationSectionHeaderView(date: date)

        guard let hostedView = UIHostingController(rootView: dateHeader).view else { return UICollectionViewCell() }
        hostedView.backgroundColor = .clear

        cell.configure(with: hostedView)

        return cell
    }

    private func setupSwipeHandling(
        _ cellView: MessageContainerView<ConversationMessageRow>
    ) {
        cellView.swipeCompletionRate = swipeNotifier.swipeCompletionRate
        swipeNotifier.add(delegate: cellView)
    }
}

extension DefaultConversationDataSource: UICollectionViewDataSource {
    func numberOfSections(in collectionView: UICollectionView) -> Int {
        sections.count
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        sections[section].cells.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = sections[indexPath.section].cells[indexPath.item]

        switch cell {
        case let .message(message):
            return createMessageCell(collectionView: collectionView, indexPath: indexPath, message: message)

        case let .dateHeader(date):
            return createDateHeader(collectionView: collectionView, indexPath: indexPath, date: date)
        }
    }
}

extension DefaultConversationDataSource: ChatLayoutDelegate {
    func sizeForItem(_ chatLayout: ChatCollectionViewLayout, of kind: ChatItemKind, at indexPath: IndexPath) -> ChatItemSize {
        switch kind {
        case .cell:
            let item = sections[indexPath.section].cells[indexPath.item]

            switch item {
            case .dateHeader:
                return .exact(
                    CGSize(
                        width: chatLayout.layoutFrame.width,
                        height: ConversationSectionHeaderView.Size.height + ConversationSectionHeaderView.Size.padding * 2
                    )
                )

            case .message:
                return .estimated(
                    CGSize(
                        width: chatLayout.layoutFrame.width,
                        height: 100
                    )
                )
            }

        case .header, .footer:
            return .auto
        }
    }

    func alignmentForItem(_ chatLayout: ChatCollectionViewLayout, of kind: ChatItemKind, at indexPath: IndexPath) -> ChatItemAlignment {
        switch kind {
        case .header:
            return .center

        case .cell:
            let item = sections[indexPath.section].cells[indexPath.item]

            switch item {
            case .message:
                return .fullWidth

            case .dateHeader:
                return .center
            }

        case .footer:
            return .trailing
        }
    }

    func interItemSpacing(_ chatLayout: ChatCollectionViewLayout, of kind: ChatItemKind, after indexPath: IndexPath) -> CGFloat? {
        8
    }

    func interSectionSpacing(_ chatLayout: ChatCollectionViewLayout, after sectionIndex: Int) -> CGFloat? {
        12
    }

    func pinningTypeForItem(_ chatLayout: ChatCollectionViewLayout, at indexPath: IndexPath) -> ChatItemPinningType? {
        let cell = sections[indexPath.section].cells[indexPath.item]
        guard case .dateHeader = cell else { return nil }
        return .top
    }
}
