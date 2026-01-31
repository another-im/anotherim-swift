import UIKit

protocol ConversationCollectionDataSource: UICollectionViewDataSource, ChatLayoutDelegate {
    var cells: [ConversationCell] { get set }
    func prepare(with collectionView: UICollectionView)
}
