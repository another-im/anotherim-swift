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
        collectionView.register(DateMessageHeaderCell.self, forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader, withReuseIdentifier: DateMessageHeaderCell.reuseIdentifier)
    }

    private func createMessageCell(
        collectionView: UICollectionView,
        indexPath: IndexPath,
        message: Message
    ) -> UICollectionViewCell {
        let dequeuedCell = collectionView.dequeueReusableCell(withReuseIdentifier: MessageCollectionCell.reuseIdentifier, for: indexPath)
        guard let cell = dequeuedCell as? MessageCollectionCell else { return dequeuedCell }

        let messageView = ConversationMessageRow(message: message)
        cell.customView.configure(with: messageView)
        setupSwipeHandling(cell.customView)

        return cell
    }

    private func createDateHeader(
        collectionView: UICollectionView,
        kind: String,
        indexPath: IndexPath
    ) -> UICollectionReusableView {
        let dequeuedView = collectionView.dequeueReusableSupplementaryView(ofKind: kind, withReuseIdentifier: DateMessageHeaderCell.reuseIdentifier, for: indexPath)
        guard let cell = dequeuedView as? DateMessageHeaderCell else { return dequeuedView }

        let section = sections[indexPath.section]
        let dateHeader = ConversationSectionHeaderView(date: section.date)

        guard let hostedView = UIHostingController(rootView: dateHeader).view else { return UICollectionReusableView() }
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
            let messageCell = createMessageCell(collectionView: collectionView, indexPath: indexPath, message: message)
            return messageCell
        }
    }

    func collectionView(_ collectionView: UICollectionView, viewForSupplementaryElementOfKind kind: String, at indexPath: IndexPath) -> UICollectionReusableView {
        createDateHeader(collectionView: collectionView, kind: kind, indexPath: indexPath)
    }
}

extension DefaultConversationDataSource: ChatLayoutDelegate {
    func sizeForItem(_ chatLayout: ChatCollectionViewLayout, of kind: ChatItemKind, at indexPath: IndexPath) -> ChatItemSize {
        switch kind {
        case .cell:
            return .estimated(
                CGSize(
                    width: chatLayout.layoutFrame.width,
                    height: 100
                )
            )

        case .header:
            return .exact(
                CGSize(
                    width: chatLayout.layoutFrame.width,
                    height: ConversationSectionHeaderView.Size.height + ConversationSectionHeaderView.Size.padding * 2
                )
            )

        case .footer:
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
            }

        case .footer:
            return .trailing
        }
    }

    func interItemSpacing(_ chatLayout: ChatCollectionViewLayout, of kind: ChatItemKind, after indexPath: IndexPath) -> CGFloat? {
        let item = sections[indexPath.section].cells[indexPath.item]
        switch item {
        case .message:
            return 8
        }
    }

    func interSectionSpacing(_ chatLayout: ChatCollectionViewLayout, after sectionIndex: Int) -> CGFloat? {
        12
    }

    func shouldPresentHeader(_ chatLayout: ChatCollectionViewLayout, at sectionIndex: Int) -> Bool {
        true
    }
}
