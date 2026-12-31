import SwiftUI

/// The kit's measures beside `SharedStyle`'s: radii, element sizes and motion, one name per place,
/// so a screen writes no number of its own (style guide 3, 3a, 5).
extension SharedStyle {
    enum Radius {
        /// a thumbnail, a small tile
        static let small: CGFloat = 8
        /// a card, a field, a wide button
        static let medium: CGFloat = 12
        /// a message's bubble (owner, 2026-12-09)
        static let bubble: CGFloat = 17
        /// a bubble's corners on the author's side where the author's bubble above or below joins it
        static let bubbleJoined: CGFloat = 6
        /// a picture's corners where it meets the words or another picture inside a bubble (Telegram's 0)
        static let mediaInner: CGFloat = 0
        /// a composer's field, rounded as a single line's capsule and kept so as it grows
        static let field: CGFloat = 18
        /// a sheet's or a floating panel's
        static let panel: CGFloat = 24
        /// the own menu's (style guide 4в8)
        static let menu: CGFloat = 32
    }

    enum Size {
        /// the least side of anything pressed (hig: 44, the Mac's toolbar item 28)
        static let hitTarget: CGFloat = isMac ? 28 : 44
        /// a round floating button: jump to the latest, to a mention
        static let floatingButton: CGFloat = 44
        /// a settings row's tile (style guide, settings icons)
        static let tile: CGFloat = 26
        /// a count's least side
        static let badge: CGFloat = 18
        /// a presence dot on a list's avatar
        static let presenceDot: CGFloat = 14
        /// the own menu's width (style guide 4в8)
        static let menuWidth: CGFloat = 250
        /// the own menu's row (style guide 4в8)
        static let menuRow: CGFloat = 42
        /// an emoji's place in the menu's full reactions (style guide 4в8), the side of a line
        static let reactionCell: CGFloat = isMac ? 32 : 36
        /// the full reactions' grid in the menu, under its search and strip: six lines and a part of the next in
        /// sight, Telegram's expanded reactions' 300 with its search taken off
        static let reactionGrid: CGFloat = isMac ? 208 : 234
        /// the seen list's tallest in the menu before it scrolls: six people and a part of the next in sight
        static let seenList: CGFloat = isMac ? 280 : 320
        /// a hairline
        static let hairline: CGFloat = 1
        /// a button under a swiped row
        static let swipeAction: CGFloat = 76
        /// the width a list line's leading mark stands in, so marks on two lines stand one under the other
        /// (style guide 4в10)
        static let markSlot: CGFloat = 18
    }

    enum Motion {
        /// a bar, a strip or a banner coming and going
        static let bar = Animation.spring(response: 0.32, dampingFraction: 0.9)
        /// a thing let go by the finger settling as a bar does, from the speed it had (a fraction of its way a second)
        static func thrown(velocity: Double) -> Animation {
            .interpolatingSpring(Spring(response: 0.32, dampingRatio: 0.9), initialVelocity: velocity)
        }
        /// the own menu lifting a row and closing
        static let menu = Animation.spring(response: 0.3, dampingFraction: 0.86)
        /// a fade
        static let fade = Animation.easeInOut(duration: 0.2)
        /// a press lies still this long before the view under it starts to give (style guide 4в8)
        static let holdBegin: TimeInterval = 0.12
        /// the view gives for this long, and the own menu opens at its end
        static let holdPress: TimeInterval = 0.2
        /// how long a press is held for the own menu
        static let hold: TimeInterval = holdBegin + holdPress
    }

    enum Dim {
        /// the ground under the own menu, darker in the dark theme where black shows less; none on the mac, where a
        /// right click's menu leaves the window as it is
        static func menu(_ scheme: ColorScheme) -> Double {
            if ProcessInfo.processInfo.isMacCatalystApp { return 0 }
            return scheme == .dark ? 0.5 : 0.35
        }
        /// a muted count, a disabled control
        static let muted: Double = 0.45
        /// the dark round and capsule over a picture
        static let overMedia: Double = 0.45
    }
}

extension SharedStyle.Colors {
    /// Over a picture or a video: the same in both themes, as the picture under it is. The kit's white and black
    /// (`Shape`, `Text`) turn over in the dark theme and would draw dark words and a light glow on a dark picture.
    enum OverMedia {
        /// words and glyphs
        static let ink = Color.white
        /// a shade, a shadow
        static let shade = Color.black
        /// a round button at rest and a capsule: grey enough to show as a disc on a black picture, dark enough for
        /// a white glyph at 3:1 on a white one with no shade
        static let wash = Color(white: 0.25).opacity(0.6)
    }
}

extension SharedStyle.Bubble {
    /// a picture at the bubble's edge stands this far in (Telegram's 2)
    static let mediaInset: CGFloat = SharedStyle.Space.x2
    /// between pictures in one bubble
    static let mediaGap: CGFloat = SharedStyle.Space.x2

    /// from the list's edge to the bubble on its author's side: the picture's place and the room round it
    static let near = edge + SharedListRowIconSize.extraSmall.size + gutterGap

    /// what a row takes of the list's width beside its column: the author's side, the far edge, the selection's circle
    @MainActor static func beside(isSelecting: Bool) -> CGFloat {
        let row = near + gutterGap + edge
        return isSelecting ? row + SharedStyle.scaled(SharedStyle.Space.x24) + gutterGap : row
    }

    /// the widest bubble in a list this wide (Telegram's): on the Mac up to 36 from the far edge and never past 472; on
    /// a phone 43 from it, in a wider list by a share of the list
    static func widest(in list: CGFloat, isMac: Bool = SharedStyle.isMac) -> CGFloat {
        guard !isMac else { return min(list - near - 36, 472) }
        let fill = list <= 500 ? list - 36 : (list * (list <= 680 ? 0.85 : 0.65)).rounded(.down)
        return fill - 7 - near
    }
}

extension SharedStyle {
    /// A measure grown with the text as a scaled metric grows it, read from the app's text size rather than from
    /// the environment, so a list's row that holds it is still drawn again only when its values change.
    @MainActor static func scaled(_ value: CGFloat, relativeTo style: UIFont.TextStyle = .body) -> CGFloat {
        guard !isMac else { return Fonts.element(value) }
        let traits = UITraitCollection(preferredContentSizeCategory: TextScale.shared.contentSizeCategory)
        return UIFontMetrics(forTextStyle: style).scaledValue(for: value, compatibleWith: traits).rounded()
    }
}
