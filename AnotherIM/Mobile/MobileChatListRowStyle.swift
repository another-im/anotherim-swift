import SwiftUI

extension ChatListRowStyle {
    /// The phone's row: roomy, a hairline between rows, the padlock before the preview.
    static let mobile = ChatListRowStyle(
        avatarSize: .medium,
        avatarGap: SharedStyle.Spacing.default,
        lineSpacing: 6,
        horizontalPadding: SharedStyle.Padding.default,
        verticalPadding: SharedStyle.Spacing.default,
        previewFont: SharedStyle.Fonts.body2,
        separators: true,
        hoverTint: false,
        showsPadlock: true,
        previewLines: 1,
        inset: 0,
        cornerRadius: 0,
        selectedTint: SharedStyle.Colors.Elements.active.opacity(0.12)
    )
}
