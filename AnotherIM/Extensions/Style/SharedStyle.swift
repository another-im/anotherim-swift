import SwiftUI
import UIKit

enum SharedStyle {
    enum Colors {
        enum Avatar {
            static let amberFill = Color(.Palette.amberFill)
            static let amberInk = Color(.Palette.amberInk)
            static let crimsonFill = Color(.Palette.crimsonFill)
            static let crimsonInk = Color(.Palette.crimsonInk)
            static let fernFill = Color(.Palette.fernFill)
            static let fernInk = Color(.Palette.fernInk)
            static let indigoFill = Color(.Palette.indigoFill)
            static let indigoInk = Color(.Palette.indigoInk)
            static let mossFill = Color(.Palette.mossFill)
            static let mossInk = Color(.Palette.mossInk)
            static let oliveFill = Color(.Palette.oliveFill)
            static let oliveInk = Color(.Palette.oliveInk)
            static let plumFill = Color(.Palette.plumFill)
            static let plumInk = Color(.Palette.plumInk)
            static let steelFill = Color(.Palette.steelFill)
            static let steelInk = Color(.Palette.steelInk)
            static let tealFill = Color(.Palette.tealFill)
            static let tealInk = Color(.Palette.tealInk)
            static let terracottaFill = Color(.Palette.terracottaFill)
            static let terracottaInk = Color(.Palette.terracottaInk)
        }

        enum Fingerprint {
            static let colors = [
                Color(.Palette.steelInk),
                Color(.Palette.crimsonInk),
                Color(.Palette.fernInk),
                Color(.Palette.plumInk),
                Color(.Palette.terracottaInk),
                Color(.Palette.steelInk),
                Color(.Palette.oliveInk),
                Color(.Palette.crimsonInk)
            ]
        }

        enum Background {
            static let dark = Color(.Material.Background.dark)
            static let light = Color(.Material.Background.light)
        }

        enum Call {
            enum Background {
                static let amber = Color(.Palette.amberBg)
                static let crimson = Color(.Palette.crimsonBg)
                static let fern = Color(.Palette.fernBg)
                static let indigo = Color(.Palette.indigoBg)
                static let moss = Color(.Palette.mossBg)
                static let olive = Color(.Palette.oliveBg)
                static let plum = Color(.Palette.plumBg)
                static let steel = Color(.Palette.steelBg)
                static let teal = Color(.Palette.tealBg)
                static let terracotta = Color(.Palette.terracottaBg)
            }
        }

        enum Chat {
            static let inbound = Color(.Material.Chat.inbound)
            static let inboundAttr = Color(.Material.Chat.inboundAttr)
            static let outboundAttr = Color(.Material.Chat.outboundAttr)
            /// our own bubble, from the accent in force (`AppAccent`): one flat dynamic colour, resolved at
            /// draw time, so a bubble's body makes neither a colour nor a gradient
            static let outbound = AppAccent.color(light: \.lightBubble, dark: \.darkFill)
            static let systemText = Color(.Material.Chat.systemText)
            /// The reply quote on our own bubble: its bar, name and wash, deep blue on the light bubble, white on the dark.
            /// Behind the words a search matched, the text over it black.
            static let searchMatch = Color(.Material.Chat.searchMatch)
            static let outboundQuote = AppAccent.color(light: \.light, dark: .white)
        }

        enum ChatBackground {
            /// the accent a breath over grey in the light theme, so our bubble stands off it
            static let base = AppAccent.color(light: \.lightGround, darkHex: 0x1B1B1B)
            static let overlay = Color(.Material.Chat.Background.overlay)
        }

        enum Elements {
            /// anotherim-js's `--accent`: the accent as words, icons and edges.
            static let active = AppAccent.color(light: \.light, dark: \.dark)
            /// Its `--accent-fill`: the accent under white words (a button,
            /// a badge, the open chat's row), deeper than `active` in Night.
            static let activeFill = AppAccent.color(light: \.light, dark: \.darkFill)
            static let inactive = Color(.Material.Elements.inactive)
        }

        enum Shape {
            static let black = Color(.Material.Shape.black)
            static let lightBorder = Color(.Material.Shape.lightBorder)
            static let separator = Color(.Material.Shape.separator)
            static let transparentLight = Color(.Material.Shape.transparentLight)
            static let white = Color(.Material.Shape.white)
        }

        enum Text {
            static let main = Color(.Material.Text.main)
            static let placeholder = Color(.Material.Text.placeholder)
            static let primaryButton = Color(.Material.Text.primaryButton)
            static let sub = Color(.Material.Text.sub)
            static let white = Color(.Material.Text.white)
        }

        enum Status {
            static let green = Color(.Status.green)
            static let greenLight = Color(.Status.greenLight)
            /// encryption switched off: the strip under the chat's header and the header's open lock
            static let notEncrypted = orange
            static let orange = Color(.Status.orange)
            static let red = Color(.Status.red)
            /// a secret chat's name and lock in the list: words, so darker than `green` in the light theme
            static let secret = Color(.Status.secret)
            static let yellow = Color(.Status.yellow)

            /// The presence dot's colour for an XMPP show (anotherim-js muc-details.ts `showTone`):
            /// free to chat lighter than plain available, away yellow, extended away orange, busy red.
            static func presence(_ show: String) -> Color {
                switch show {
                case "chat": greenLight
                case "away": yellow
                case "xa": orange
                case "dnd": red
                default: green
                }
            }
        }
    }

    enum Avatar {
        struct Style {
            let fill: Color
            let ink: Color
            let callBackground: Color
        }

        private static let styles = [
            Style(fill: Colors.Avatar.terracottaFill, ink: Colors.Avatar.terracottaInk, callBackground: Colors.Call.Background.terracotta),
            Style(fill: Colors.Avatar.amberFill, ink: Colors.Avatar.amberInk, callBackground: Colors.Call.Background.amber),
            Style(fill: Colors.Avatar.oliveFill, ink: Colors.Avatar.oliveInk, callBackground: Colors.Call.Background.olive),
            Style(fill: Colors.Avatar.mossFill, ink: Colors.Avatar.mossInk, callBackground: Colors.Call.Background.moss),
            Style(fill: Colors.Avatar.fernFill, ink: Colors.Avatar.fernInk, callBackground: Colors.Call.Background.fern),
            Style(fill: Colors.Avatar.tealFill, ink: Colors.Avatar.tealInk, callBackground: Colors.Call.Background.teal),
            Style(fill: Colors.Avatar.steelFill, ink: Colors.Avatar.steelInk, callBackground: Colors.Call.Background.steel),
            Style(fill: Colors.Avatar.indigoFill, ink: Colors.Avatar.indigoInk, callBackground: Colors.Call.Background.indigo),
            Style(fill: Colors.Avatar.plumFill, ink: Colors.Avatar.plumInk, callBackground: Colors.Call.Background.plum),
            Style(fill: Colors.Avatar.crimsonFill, ink: Colors.Avatar.crimsonInk, callBackground: Colors.Call.Background.crimson)
        ]

        static func style(for bareJID: String) -> Style {
            styles[index(for: bareJID)]
        }

        static func letter(for bareJID: String) -> String {
            let uppercased = String(bareJID.prefix(1)).uppercased()
            return String(uppercased.prefix(1))
        }

        private static func index(for bareJID: String) -> Int {
            var hash: UInt64 = 14_695_981_039_346_656_037

            for byte in bareJID.utf8 {
                hash ^= UInt64(byte)
                hash &*= 1_099_511_628_211
            }

            return Int(hash % UInt64(styles.count))
        }
    }

    /// The app's type: the system's text styles under our names, so the
    /// Mac, which has no Dynamic Type, can draw them at its own sizes
    /// (`MacType`) and at the reader's text size. On the iPhone and the
    /// iPad a name is the system's style, nothing more. Every text takes
    /// its font here: a style's name, or a place's where one repeats.
    @MainActor
    enum Fonts {
        static var largeTitle: Font { style(.largeTitle) }
        static var title: Font { style(.title) }
        static var title2: Font { style(.title2) }
        static var title3: Font { style(.title3) }
        static var headline: Font { style(.headline) }
        static var body: Font { style(.body) }
        static var callout: Font { style(.callout) }
        static var subheadline: Font { style(.subheadline) }
        static var footnote: Font { style(.footnote) }
        static var caption: Font { style(.caption) }
        static var caption2: Font { style(.caption2) }

        /// A message's words.
        static var messageText: Font { callout }
        /// Code in a message.
        static var messageCode: Font { callout.monospaced() }
        /// Who wrote it, over the words.
        static var messageSender: Font { subheadline.weight(.semibold) }
        /// The time and the marks at a bubble's foot, the forward's line.
        static var messageMeta: Font { caption2 }
        /// The composer's field and its prompt.
        static var composer: Font { body }
        /// A chat's or a contact's name in a list.
        static var rowTitle: Font { callout.weight(.semibold) }
        /// The last message under it.
        static var rowPreview: Font { subheadline }
        /// The date and the small marks beside it.
        static var rowDate: Font { caption }
        /// A count on the accent.
        static var badge: Font { caption2.bold() }
        /// A screen's title in its bar.
        static var screenTitle: Font { headline }
        /// A wide button's words.
        static var button: Font { title3.weight(.semibold) }
        /// A section's title over its rows, in small capitals.
        static var sectionTitle: Font { caption.weight(.semibold) }
        /// A section's note under its rows.
        static var sectionNote: Font { footnote }
        /// A glyph in a bar or a row.
        static var glyph: Font { title3 }
        /// A glyph filling a shape of a fixed side (a call's round button): it follows the shape, not the text size.
        static func shapeGlyph(_ size: CGFloat, weight: Font.Weight) -> Font { .system(size: size, weight: weight) }

        /// The composer's for UIKit, at the reader's text size.
        static var composerUIFont: UIFont { uiFont(.body, .body) }

        /// `messageText` and `messageCode` for UIKit, which measures a bubble's last line.
        static var messageTextUIFont: UIFont { uiFont(.callout, .callout) }
        static var messageCodeUIFont: UIFont {
            let font = messageTextUIFont
            return font.fontDescriptor.withDesign(.monospaced).map { UIFont(descriptor: $0, size: 0) } ?? font
        }

        private static func uiFont(_ style: Font.TextStyle, _ uiStyle: UIFont.TextStyle) -> UIFont {
            if isMac { return .systemFont(ofSize: MacType.size(style) * TextScale.shared.macFactor) }
            return .preferredFont(
                forTextStyle: uiStyle,
                compatibleWith: UITraitCollection(preferredContentSizeCategory: TextScale.shared.contentSizeCategory)
            )
        }

        /// A page of text laid out in columns of characters (a licence), for UIKit: on a phone small enough for a line
        /// of 72, in a wide window's pane at a caption's size.
        static func longTextUIFont(inPane: Bool) -> UIFont {
            if isMac { return .monospacedSystemFont(ofSize: MacType.size(.caption2) * TextScale.shared.macFactor, weight: .regular) }
            // the number is scaled, not the font: scaledFont rounds to whole points
            let size = UIFontMetrics(forTextStyle: .caption2).scaledValue(
                for: inPane ? 11 : 8.5,
                compatibleWith: UITraitCollection(preferredContentSizeCategory: TextScale.shared.contentSizeCategory)
            )
            return .monospacedSystemFont(ofSize: size, weight: .regular)
        }

        /// A size drawn beside the text (a glyph's frame, an avatar):
        /// `value` at the default text size, scaled with the reader's step.
        static func element(_ value: CGFloat) -> CGFloat {
            (value * TextScale.shared.elementFactor).rounded()
        }

        private static func style(_ style: Font.TextStyle) -> Font {
            guard isMac else { return .system(style) }
            return .system(size: MacType.size(style) * TextScale.shared.macFactor, weight: style == .headline ? .semibold : .regular)
        }
    }

    /// The one scale of distances: around a thing (padding) and between
    /// things (spacing). A distance is one of these; a place that repeats
    /// has a name of its own below (`Bubble`, `Composer`, `Label`).
    enum Space {
        static let x2: CGFloat = 2
        static let x4: CGFloat = 4
        static let x6: CGFloat = 6
        static let x8: CGFloat = 8
        static let x12: CGFloat = 12
        static let x16: CGFloat = 16
        static let x20: CGFloat = 20
        static let x24: CGFloat = 24
        static let x32: CGFloat = 32
        static let x48: CGFloat = 48
    }

    /// The one scale of rounding: one kind of thing, one step. An end round all the way is a `Capsule`.
    enum Radius {
        /// a hat's tag, a tile inside a quote, an icon in a bar
        static let x4: CGFloat = 4
        /// a picture, a tile, anything inside a bubble, a bubble's corner where the author's next one joins it
        static let x8: CGFloat = 8
        /// a card, a wide button, a form's or a search's field, the ground of a code, the wash under the chosen one
        static let x12: CGFloat = 12
        /// a bubble, the field a message is written in, a call's small video
        static let x16: CGFloat = 16
        /// a panel floating over a screen
        static let x24: CGFloat = 24
        /// the own menu
        static let x32: CGFloat = 32
    }

    /// The shadows: one kind of thing, one shadow, the same on the phone and the Mac. Black in both themes, a light one
    /// glows.
    struct Shadow {
        let opacity: Double
        let radius: CGFloat
        let y: CGFloat

        /// a small thing raised off its ground: a round button, the camera on an own picture
        static let raised = Shadow(opacity: 0.08, radius: Space.x12, y: Space.x4)
        /// a panel or a small video floating over the screen
        static let floating = Shadow(opacity: 0.15, radius: Space.x16, y: Space.x4)
        /// a glyph on a picture, to be read on a light one
        static let overMedia = Shadow(opacity: 0.33, radius: Space.x2, y: 0)
    }

    /// A row of a form or a list in a card: room over and under its words.
    /// The Mac's own rows are drawn for its small type and leave ours at
    /// the card's edge; the iPhone's keep their height, so less is added.
    enum Row {
        /// on the Mac a row as compact as the system settings' own, on the phone the system's
        static let vertical: CGFloat = isMac ? Space.x6 : Space.x8
        /// Beside the words: the system's own row's on each platform, so
        /// a row with these and a plain one start at one line.
        static let side: CGFloat = isMac ? Space.x16 : Space.x20
        static let insets = EdgeInsets(top: vertical, leading: side, bottom: vertical, trailing: side)
        /// the shortest row: the touch target the guidelines ask for on the phone, a pointer's on the mac
        static let minHeight: CGFloat = isMac ? 32 : 44
    }

    /// Words on a ground of their own: room over and under them, so they
    /// never touch its edge.
    enum Label {
        /// A count or a mark in small type: a reaction, a tag's number, a time on a picture.
        static let badge = EdgeInsets(top: Space.x2, leading: Space.x6, bottom: Space.x2, trailing: Space.x6)
        /// A hat beside a name, within the name's line.
        static let tag = EdgeInsets(top: Space.x2, leading: Space.x4, bottom: Space.x2, trailing: Space.x4)
        /// A line in a pill: a day, a notice, a role.
        static let pill = EdgeInsets(top: Space.x4, leading: Space.x8, bottom: Space.x4, trailing: Space.x8)
        /// A pill that is pressed: a folder.
        static let chip = EdgeInsets(top: Space.x8, leading: Space.x12, bottom: Space.x8, trailing: Space.x12)
    }

    enum Input {
        static let padding: CGFloat = 8
        static let externalPadding: CGFloat = 24
    }
}

// MARK: - The Mac's measure

extension SharedStyle {
    /// The Mac's measure (Mac Catalyst, "Optimize for Mac": its points are
    /// the Mac's own, unscaled): elements for a pointer, compact as
    /// anotherim-js's desktop window draws them (the user, 2026-11-16: the
    /// type "does not match elements size (which should also be
    /// decreased)"), its type the system's. The one switch for every size
    /// here with a Mac value; the iPhone, and the iPad, which is touched,
    /// keep the touch measure.
    nonisolated static let isMac: Bool = {
        #if DEBUG
            // `-MacMeasure YES`: an iPad simulator drawn at the Mac's
            // measure, the nearest a simulator comes to the Mac
            // (TextSizeLiveUITests, MAC_MEASURE=1).
            if UserDefaults.standard.bool(forKey: "MacMeasure") { return true }
        #endif
        return ProcessInfo.processInfo.isMacCatalystApp
    }()

    enum TopBar {
        static let height: CGFloat = 52
        /// The whole bar below the status bar: the row and the gap under it.
        static let barHeight: CGFloat = height + Space.x4
        /// Over a sheet's bar, which has no status bar above it: the
        /// grabber's room, clear of the sheet's rounded top.
        static let sheetTopRoom: CGFloat = 12
        /// A bar button's box: a finger's, the Mac's a toolbar item's
        /// (anotherim-js's `--tool-button`).
        static let actionsHeight: CGFloat = isMac ? 28 : 44
        /// The wide window's bar: a Mac toolbar's height, no gap under it.
        static let wideHeight: CGFloat = 52
    }

    enum SearchBar {
        static let fieldHeight: CGFloat = isMac ? 30 : 44
        /// Above and below the field.
        static let verticalPadding: CGFloat = isMac ? 8 : 12
    }

    /// A chat list row (`ChatListRow`); its avatar is `SharedListRowIconSize.chatList`.
    enum ChatList {
        /// Above and below a row's avatar.
        static let rowPadding: CGFloat = isMac ? 6 : 8
        /// The last message's lines, under the name: every row three lines high, the Mac's too
        static let previewLines = 2
    }

    /// The wide window's rail (`MainRail`) and an item of it or of the tab bar (`MainItemFace`).
    enum Rail {
        static let width: CGFloat = isMac ? 80 : 76
        static let iconHeight: CGFloat = isMac ? 22 : 26
        /// Above and below an item's icon and title.
        static let itemPadding: CGFloat = Space.x4
    }

    /// A message's bubble (`ChatMessageRow`): steps of the scale, the same on the phone, the iPad and the Mac (owner,
    /// 2026-12-31).
    enum Bubble {
        /// From the list's edge to the row's first and last thing.
        static let edge: CGFloat = Space.x8
        /// Between the sender's picture and the bubble.
        static let gutterGap: CGFloat = Space.x4
        /// Under a row of the chat, closer where the author's next bubble joins this one. There is none over a row, so one
        /// landing above changes no height.
        static func rowGap(joined: Bool = false) -> CGFloat { joined ? Space.x2 : Space.x6 }

        static let side: CGFloat = Space.x12
        /// Over the words, under a quote too.
        static let top: CGFloat = Space.x6
        static let bottom: CGFloat = Space.x6
        /// Under the sender's name or the forward's line.
        static let underName: CGFloat = Space.x2
        /// Over a picture, a file, a card, and under a name or a quote.
        static let cardTop: CGFloat = Space.x8
        static let cardUnderHead: CGFloat = Space.x4
        /// From the words to the reactions, from a picture or a card to the time under it, from the last line's end to the
        /// time on it.
        static let gap: CGFloat = Space.x4
        /// The buttons under a bubble, at least, while the column has the room.
        static let keysWidth: CGFloat = 260
    }

    /// The composer's bar (`ChatComposer`): about 46 high on the Mac,
    /// a thin line under the chat.
    enum Composer {
        /// Above and below the field and buttons.
        static let barPadding: CGFloat = isMac ? Space.x6 : Space.x8
        /// The field's, above and below the words.
        static let fieldPadding: CGFloat = 8
        /// Round a button's glyph.
        static let buttonPadding: CGFloat = 8
        /// The square a button's glyph stands in, whichever glyph it is.
        static let glyphSide: CGFloat = isMac ? 20 : 24
        static let gapAbove: CGFloat = 8
        /// From the field's edge to the sender's picture in it, and from the picture to the first line's words.
        static let faceInset: CGFloat = 6
        /// the list of accounts to send as; an address longer than it fades out at its edge
        static let accountsWidth: CGFloat = 260
        /// The bar in the composer's place while the chat is searched: one line, no field.
        static let searchHeight: CGFloat = 40
    }
}
