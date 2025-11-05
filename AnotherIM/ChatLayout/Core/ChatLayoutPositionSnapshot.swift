import UIKit

/// Represents content offset position expressed by the specific item and it offset from the top or bottom edge.
struct ChatLayoutPositionSnapshot: Hashable, Sendable {
    enum Edge: Hashable, Sendable {
        case top
        case bottom
    }

    var indexPath: IndexPath

    var kind: ChatItemKind

    var edge: Edge

    var offset: CGFloat

    // MARK: - Constructors

    /// Constructor
    /// - Parameters:
    ///   - indexPath: Item's `IndexPath`
    ///   - edge: The edge of the offset.
    ///   - offset: The offset from the `edge`.
    ///   - kind: Kind of item at the `indexPath`
    init(
        indexPath: IndexPath,
        kind: ChatItemKind,
        edge: Edge,
        offset: CGFloat = 0
    ) {
        self.indexPath = indexPath
        self.edge = edge
        self.offset = offset
        self.kind = kind
    }

    /// Constructor
    /// - Parameters:
    ///   - indexPath: Item's `IndexPath`
    ///   - edge: The edge of the offset.
    ///   - offset: The offset from the `edge`.
    init(
        indexPath: IndexPath,
        edge: Edge,
        offset: CGFloat = 0
    ) {
        self.indexPath = indexPath
        self.edge = edge
        self.offset = offset
        kind = .cell
    }
}
