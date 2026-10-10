import SwiftUI

extension ChatListRowStyle {
    /// The phone's row: roomy, a hairline between rows, the padlock before the preview.
    static let mobile = ChatListRowStyle(
        avatarGap: SharedStyle.Spacing.default,
        lineSpacing: 6,
        horizontalPadding: SharedStyle.Padding.default,
        verticalPadding: SharedStyle.Spacing.default,
        previewFont: SharedStyle.Fonts.body2,
        separators: true,
        hoverTint: false,
        showsPadlock: true
    )
}
