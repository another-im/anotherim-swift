import SwiftUI

extension ChatPaneStyle {
    /// The phone's chat: tailed bubbles in the gradient, the meta in a row
    /// under the words, day separators and calls in pills, the composer's
    /// buttons on discs.
    static let mobile = ChatPaneStyle(
        bubble: Bubble(
            cornerRadius: SharedStyle.CornerRadius.default,
            hasTail: true,
            horizontalPadding: 10,
            verticalPadding: 8,
            inlineMeta: false,
            outgoingFill: nil,
            incomingFill: SharedStyle.Colors.Chat.inbound,
            outgoingInk: nil,
            incomingMeta: nil,
            bodyFont: SharedStyle.Fonts.body2,
            metaFont: SharedStyle.Fonts.sub1,
            maxWidthFraction: nil,
            maxWidth: 560
        ),
        groupedSpacing: 4,
        groupSpacing: 4,
        rowBottomPadding: 4,
        rowInset: SharedStyle.Padding.small,
        plainSystemRows: false,
        flatComposer: false,
        composerHorizontalPadding: SharedStyle.Padding.default,
        composerVerticalPadding: SharedStyle.Padding.small
    )
}
