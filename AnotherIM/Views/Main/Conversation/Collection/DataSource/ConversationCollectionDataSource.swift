import UIKit

protocol ConversationCollectionDataSource: UICollectionViewDataSource, ChatLayoutDelegate {
    var sections: [ConversationSection] { get set }

    func prepare(with collectionView: UICollectionView)
}
