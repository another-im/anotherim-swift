import another_xmpp_swift
import SwiftUI

final class DefaultConversationDataSource: NSObject, ConversationCollectionDataSource {
    var cells: [ConversationCell] = []

    func prepare(with collectionView: UICollectionView) {
        collectionView.register(
            ChatHostingCell.self,
            forCellWithReuseIdentifier: ChatHostingCell.reuseIdentifier
        )
    }
}

// MARK: - Data Source

extension DefaultConversationDataSource: UICollectionViewDataSource {
    func numberOfSections(in _: UICollectionView) -> Int {
        1
    }

    func collectionView(_: UICollectionView, numberOfItemsInSection _: Int) -> Int {
        cells.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        guard let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: ChatHostingCell.reuseIdentifier,
            for: indexPath
        ) as? ChatHostingCell else { return UICollectionViewCell() }

        switch cells[indexPath.item] {
        case let .messages(conversation, messages):
            cell.host {
                ConversationMessageGroup(
                    conversation: conversation,
                    messages: messages
                )
            }

        case let .dateHeader(date):
            cell.host { ConversationSectionHeaderView(date: date) }
        }

        return cell
    }
}

// MARK: - Layout Delegate

extension DefaultConversationDataSource: ChatLayoutDelegate {
    func sizeForItem(_ chatLayout: ChatCollectionViewLayout, at indexPath: IndexPath) -> ChatItemSize {
        switch cells[indexPath.item] {
        case .dateHeader:
            return .exact(
                CGSize(
                    width: chatLayout.layoutFrame.width,
                    height: ConversationSectionHeaderView.Size.height
                        + ConversationSectionHeaderView.Size.padding * 2
                )
            )

        case .messages:
            return .estimated(
                CGSize(
                    width: chatLayout.layoutFrame.width,
                    height: 100
                )
            )
        }
    }

    func alignmentForItem(_: ChatCollectionViewLayout, at indexPath: IndexPath) -> ChatItemAlignment {
        switch cells[indexPath.item] {
        case .messages: return .fullWidth
        case .dateHeader: return .center
        }
    }

    func pinningTypeForItem(_: ChatCollectionViewLayout, at indexPath: IndexPath) -> ChatItemPinningType? {
        nil
    }

    func interItemSpacing(_: ChatCollectionViewLayout, after _: IndexPath) -> CGFloat? {
        8
    }

    func interSectionSpacing(_: ChatCollectionViewLayout, after _: Int) -> CGFloat? {
        12
    }
}
