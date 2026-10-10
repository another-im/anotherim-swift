import SwiftUI

extension ChatPaneStyle {
    /// The chat on a desk, Signal Desktop's (the user, 2026-10-10: "For UI
    /// margins etc, system messages, bubbles design, input bar, buttons --
    /// we are looking at Signal"): round 18px bubbles with no tail, 12px by
    /// 7px inside, the time and ticks at the foot of the last line; ours in
    /// Signal's blue with white words, theirs grey; 2px between one
    /// author's bubbles and 10px where the author changes, at most 70% of
    /// the pane; the 16px gutter; day separators and calls as plain centred
    /// lines; the composer's glyphs flat beside a pill field.
    static let desktop = ChatPaneStyle(
        bubble: Bubble(
            cornerRadius: SharedStyle.Platform.web(18),
            hasTail: false,
            horizontalPadding: SharedStyle.Platform.web(12),
            verticalPadding: SharedStyle.Platform.web(7),
            inlineMeta: true,
            outgoingFill: SharedStyle.Colors.Chat.deskOutbound,
            incomingFill: SharedStyle.Colors.Chat.deskInbound,
            outgoingInk: .white,
            incomingMeta: SharedStyle.Colors.Text.sub,
            bodyFont: SharedStyle.Fonts.body2,
            metaFont: .system(size: SharedStyle.Platform.web(11)),
            maxWidthFraction: 0.7,
            maxWidth: SharedStyle.Platform.web(560)
        ),
        groupedSpacing: SharedStyle.Platform.web(2),
        groupSpacing: SharedStyle.Platform.web(10),
        rowBottomPadding: 0,
        rowInset: SharedStyle.Platform.web(16),
        plainSystemRows: true,
        flatComposer: true,
        composerHorizontalPadding: SharedStyle.Platform.web(16),
        composerVerticalPadding: SharedStyle.Platform.web(10)
    )
}
