import another_xmpp_swift
import SwiftUI

typealias MessageCollectionCell = ContainerCollectionViewCell<MessageContainerView<ConversationMessageRow>>
typealias MessageGroupCollectionCell = ContainerCollectionViewCell<MessageGroupContainerView<ConversationMessageGroup>>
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
        collectionView.register(MessageGroupCollectionCell.self, forCellWithReuseIdentifier: MessageGroupCollectionCell.reuseIdentifier)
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

    private func createMessageGroupCell(
        collectionView: UICollectionView,
        indexPath: IndexPath,
        messageGroup: [Message]
    ) -> UICollectionViewCell {
        guard let cell = collectionView.dequeueReusableCell(withReuseIdentifier: MessageGroupCollectionCell.reuseIdentifier, for: indexPath) as? MessageGroupCollectionCell
        else {
            return UICollectionViewCell()
        }

        let groupView = ConversationMessageGroup(group: messageGroup)
        cell.customView.configure(with: groupView)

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
    func numberOfSections(in _: UICollectionView) -> Int {
        sections.count
    }

    func collectionView(_: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        sections[section].cells.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = sections[indexPath.section].cells[indexPath.item]

        switch cell {
        case let .message(message):
            return createMessageCell(collectionView: collectionView, indexPath: indexPath, message: message)

        case let .messageGroup(messages):
            return createMessageGroupCell(collectionView: collectionView, indexPath: indexPath, messageGroup: messages)

        case let .dateHeader(date):
            return createDateHeader(collectionView: collectionView, indexPath: indexPath, date: date)
        }
    }
}

extension DefaultConversationDataSource: ChatLayoutDelegate {
    func sizeForItem(_ chatLayout: ChatCollectionViewLayout, at indexPath: IndexPath) -> ChatItemSize {
        let item = sections[indexPath.section].cells[indexPath.item]

        switch item {
        case .dateHeader:
            return .exact(
                CGSize(
                    width: chatLayout.layoutFrame.width,
                    height: ConversationSectionHeaderView.Size.height + ConversationSectionHeaderView.Size.padding * 2
                )
            )

        case .message, .messageGroup:
            return .estimated(
                CGSize(
                    width: chatLayout.layoutFrame.width,
                    height: 100
                )
            )
        }
    }

    func alignmentForItem(_: ChatCollectionViewLayout, at indexPath: IndexPath) -> ChatItemAlignment {
        let item = sections[indexPath.section].cells[indexPath.item]

        switch item {
        case .message, .messageGroup:
            return .fullWidth

        case .dateHeader:
            return .center
        }
    }

    func interItemSpacing(_: ChatCollectionViewLayout, after _: IndexPath) -> CGFloat? {
        8
    }

    func interSectionSpacing(_: ChatCollectionViewLayout, after _: Int) -> CGFloat? {
        12
    }

    func pinningTypeForItem(_: ChatCollectionViewLayout, at indexPath: IndexPath) -> ChatItemPinningType? {
        let cell = sections[indexPath.section].cells[indexPath.item]
        guard case .dateHeader = cell else { return nil }
        return .top
    }
}
