import Foundation

/// Represents pinning behavour of the element.
public enum ChatItemPinningType: Hashable, Sendable {
    /// Represents top edge of the visible area.
    case top

    /// Represents bottom edge of the visible area.
    case bottom
}
