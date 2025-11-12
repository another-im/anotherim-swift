import UIKit

enum ChatItemKind: CaseIterable, Hashable, Sendable {
    case header
    case cell
    case footer

    init(_ elementKind: String) {
        switch elementKind {
        case UICollectionView.elementKindSectionHeader:
            self = .header

        case UICollectionView.elementKindSectionFooter:
            self = .footer

        default:
            preconditionFailure("Unsupported supplementary view kind: \(elementKind).")
        }
    }

    var isSupplementaryItem: Bool {
        switch self {
        case .cell:
            false

        case .footer, .header:
            true
        }
    }

    @MainActor
    var supplementaryElementStringType: String {
        switch self {
        case .cell:
            preconditionFailure("Cell type is not a supplementary view.")

        case .header:
            UICollectionView.elementKindSectionHeader

        case .footer:
            UICollectionView.elementKindSectionFooter
        }
    }

    static var allCases: [ChatItemKind] { [.header, .cell, .footer] }
}
