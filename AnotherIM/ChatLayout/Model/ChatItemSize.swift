import UIKit

/// Represents desired item size.
enum ChatItemSize: Hashable, Sendable {
    /// Item size should be fully calculated by the `ChatCollectionViewLayout`.
    /// Initial estimated size will be taken from `ChatLayoutSettings`.
    case auto

    /// Item size should be fully calculated by the `ChatCollectionViewLayout`.
    /// Initial estimated size should be taken from the value provided.
    case estimated(CGSize)

    /// Item size should be exactly equal to the value provided.
    case exact(CGSize)

    /// Represents current item size case type.
    enum CaseType: Hashable, CaseIterable, Sendable {
        case auto
        case estimated
        case exact
    }

    /// Returns current item size case type.
    var caseType: CaseType {
        switch self {
        case .auto:
            .auto

        case .estimated:
            .estimated

        case .exact:
            .exact
        }
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(caseType)
        switch self {
        case .auto:
            break

        case let .estimated(size):
            hasher.combine(size.width)
            hasher.combine(size.height)

        case let .exact(size):
            hasher.combine(size.width)
            hasher.combine(size.height)
        }
    }
}
