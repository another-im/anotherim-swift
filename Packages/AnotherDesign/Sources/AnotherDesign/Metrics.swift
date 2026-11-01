import SwiftUI

/// Spacing: 4, 8, 12, 16, 20.
public enum Space {
    public static let tight: CGFloat = 4
    public static let small: CGFloat = 8
    public static let medium: CGFloat = 12
    public static let regular: CGFloat = 16
    public static let large: CGFloat = 20
}

public enum Bubble {
    public static let radius: CGFloat = 18
    /// The corner where two bubbles of one run meet.
    public static let joinedRadius: CGFloat = 4
    public static let padding = EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12)
    /// As anotherim-js: a bubble is at most min(78%, ~72 characters) of the
    /// transcript's width. Scale `readableWidth` with `@ScaledMetric(relativeTo: .body)`.
    public static let maxWidthFraction: CGFloat = 0.78
    public static let readableWidth: CGFloat = 560
    /// The transcript's side margin.
    public static let gutter: CGFloat = 12
}

public enum AvatarSize {
    public static let small: CGFloat = 28
    public static let list: CGFloat = 40
    public static let header: CGFloat = 56
    public static let profile: CGFloat = 104
}
