import Foundation

enum UIConstants {
    // MARK: - Common
    enum Common {
        static let tabBarHeight: CGFloat = 60
        static let chatInputBottomPadding: CGFloat = 60
    }

    // MARK: - Top bar (header)
    enum TopBar {
        static let height: CGFloat = 52
        static let actionsHeight: CGFloat = 44
        static let searchHeight: CGFloat = 52
        static let searchFieldHeight: CGFloat = 36
        static let searchPullDistance: CGFloat = 52
    }

    // MARK: - Paddings
    enum Padding {
        static let `default`: CGFloat = 16
        static let medium: CGFloat = 12
        static let small: CGFloat = 8
    }

    // MARK: - Spacings
    enum Spacing {
        static let big: CGFloat = 16
        static let `default`: CGFloat = 12
        static let halfBig: CGFloat = 8
        static let medium: CGFloat = 6
        static let small: CGFloat = 4
    }

    // MARK: - Corner Radiuses
    enum CornerRadius {
        static let `default`: CGFloat = 12
        static let medium: CGFloat = 24
        static let big: CGFloat = 32
    }

    // MARK: - Inputs
    enum Input {
        static let padding: CGFloat = 8
        static let externalPadding: CGFloat = 24
    }
}
