import SwiftUI

/// How the open chat is drawn, per layout (MobileChatPaneStyle,
/// DesktopChatPaneStyle): the bubbles, the rows between them that are not
/// said by anyone (day separators, calls, unreadable runs), and the
/// composer. The views read it from `ChatPaneStyle.for(layout)`.
struct ChatPaneStyle {
    struct Bubble {
        let cornerRadius: CGFloat
        /// The phone's tail: the corner by the author's side left square.
        let hasTail: Bool
        let horizontalPadding: CGFloat
        let verticalPadding: CGFloat
        /// Time and ticks at the foot of the last line, inside the bubble (Signal), or a row of their own under the text.
        let inlineMeta: Bool
        /// Our bubbles' fill; nil for the phone's gradient.
        let outgoingFill: Color?
        let incomingFill: Color
        /// Our bubbles' words and meta; nil for the phone's inks.
        let outgoingInk: Color?
        /// Their bubbles' time and ticks; nil for the phone's ink.
        let incomingMeta: Color?
        let bodyFont: Font
        let metaFont: Font
        /// A share of the row's width, or nil for the phone's `min(70% of the screen, 560)`.
        let maxWidthFraction: CGFloat?
        let maxWidth: CGFloat
    }

    let bubble: Bubble
    /// Between a row and the one before it when one author runs on, and when the author changes.
    let groupedSpacing: CGFloat
    let groupSpacing: CGFloat
    /// Under every row.
    let rowBottomPadding: CGFloat
    /// The rows' inset from the pane's sides.
    let rowInset: CGFloat
    /// Day separators, calls and unreadable runs as plain centred lines (Signal) instead of pills.
    let plainSystemRows: Bool
    /// The composer: flat glyphs beside a pill field (Signal), or the phone's discs.
    let flatComposer: Bool
    let composerHorizontalPadding: CGFloat
    let composerVerticalPadding: CGFloat

    static func `for`(_ layout: AppLayout) -> ChatPaneStyle {
        layout == .desktop ? .desktop : .mobile
    }
}
