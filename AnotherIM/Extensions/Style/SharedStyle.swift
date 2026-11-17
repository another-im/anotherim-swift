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
            static let attachmentAttr = Color(.Material.Chat.attachmentAttr)
            static let inbound = Color(.Material.Chat.inbound)
            static let inboundAttr = Color(.Material.Chat.inboundAttr)
            static let outboundAttr = Color(.Material.Chat.outboundAttr)
            static let outboundEndGradient = Color(.Material.Chat.outboundEndGradient)
            static let outboundStartGradient = Color(.Material.Chat.outboundStartGradient)
            static let systemText = Color(.Material.Chat.systemText)
            /// The reply quote on our own bubble: its bar, name and wash, deep blue on the light bubble, white on the dark.
            static let outboundQuote = Color(.Material.Chat.outboundQuote)
        }

        enum ChatBackground {
            static let base = Color(.Material.Chat.Background.base)
            static let gradient1 = Color(.Material.Chat.Background.gradient1)
            static let gradient2 = Color(.Material.Chat.Background.gradient2)
            static let gradient3 = Color(.Material.Chat.Background.gradient3)
            static let gradient4 = Color(.Material.Chat.Background.gradient4)
            static let gradient5 = Color(.Material.Chat.Background.gradient5)
            static let overlay = Color(.Material.Chat.Background.overlay)
        }

        enum Elements {
            /// anotherim-js's `--accent`: the accent as words, icons and edges.
            static let active = Color(.Material.Elements.active)
            /// Its `--accent-fill`: the accent under white words (a button,
            /// a badge, the open chat's row), deeper than `active` in Night.
            static let activeFill = Color(.Material.Elements.activeFill)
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
            static let orange = Color(.Status.orange)
            static let red = Color(.Status.red)
            static let yellow = Color(.Status.yellow)
            static let blue = Color(.Palette.indigoInk)

            /// The presence dot's colour for an XMPP show (`chat`, `away`,
            /// `xa`, `dnd`; anything else is plain available), as the
            /// contacts list, the contact's page and our own status draw it.
            static func presence(_ show: String) -> Color {
                switch show {
                case "chat": green
                case "away": yellow
                case "xa": orange
                case "dnd": red
                default: greenLight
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

    /// The app's type scale. Each font is its design size at the default
    /// Dynamic Type setting, by the reader's text size and the platform's
    /// proportion (`TextScale`), and grows and shrinks with Dynamic Type
    /// like the text style it is `relativeTo` (not on the Mac, whose base
    /// is the system's body size). Read in a view's body, a font is drawn
    /// again when the text size changes.
    @MainActor
    enum Fonts {
        static var head1l: Font { TextScale.shared.fonts.head1l }
        static var head1r: Font { TextScale.shared.fonts.head1r }
        static var head1semibold: Font { TextScale.shared.fonts.head1semibold }
        static var head2: Font { TextScale.shared.fonts.head2 }
        static var head2semibold: Font { TextScale.shared.fonts.head2semibold }
        static var title1: Font { TextScale.shared.fonts.title1 }
        static var title2semibold: Font { TextScale.shared.fonts.title2semibold }
        static var body1: Font { TextScale.shared.fonts.body1 }
        static var body1semibold: Font { TextScale.shared.fonts.body1semibold }
        static var body2: Font { TextScale.shared.fonts.body2 }
        static var body2semibold: Font { TextScale.shared.fonts.body2semibold }
        static var body3: Font { TextScale.shared.fonts.body3 }
        static var body3semibold: Font { TextScale.shared.fonts.body3semibold }
        static var body4: Font { TextScale.shared.fonts.body4 }
        static var sub1: Font { TextScale.shared.fonts.sub1 }
        static var sub2: Font { TextScale.shared.fonts.sub2 }
        static var icon: Font { TextScale.shared.fonts.icon }
        /// The system's body (SF, not rounded) at the factor: what a
        /// text with no font of its own is drawn in (`TextScaleBody`) --
        /// the lists' and settings' rows, plain buttons and labels.
        static var systemBody: Font { TextScale.shared.fonts.systemBody }

        /// A size drawn beside the text (a glyph's frame, an avatar):
        /// `value` at the default text size, scaled with the reader's step.
        static func element(_ value: CGFloat) -> CGFloat {
            (value * TextScale.shared.elementFactor).rounded()
        }

        /// A size of its own for words outside the type scale (a badge's
        /// count, a reaction's emoji), at the reader's text size and, on the
        /// iPhone and iPad, Dynamic Type relative to `style`.
        static func scaled(
            _ size: CGFloat,
            weight: UIFont.Weight = .regular,
            design: UIFontDescriptor.SystemDesign = .default,
            relativeTo style: Font.TextStyle
        ) -> Font {
            FontSet.font(
                TextScale.shared.fonts.size(size),
                weight,
                design: design,
                relativeTo: TextScale.followsDynamicType ? style : nil
            )
        }

        /// body1's face for UIKit (the Mac's composer): SF Rounded 18 at
        /// the platform's size, with Dynamic Type where it applies.
        static var body1UIFont: UIFont {
            TextScale.shared.fonts.body1UIFont
        }
    }

    /// The type scale at one factor (`TextScale`).
    struct FontSet {
        let head1l: Font
        let head1r: Font
        let head1semibold: Font
        let head2: Font
        let head2semibold: Font
        let title1: Font
        let title2semibold: Font
        let body1: Font
        let body1semibold: Font
        let body2: Font
        let body2semibold: Font
        let body3: Font
        let body3semibold: Font
        let body4: Font
        let sub1: Font
        let sub2: Font
        let icon: Font
        let systemBody: Font
        let body1UIFont: UIFont
        let factor: Double
        /// The Mac's sizes (`MacType`) in place of the iPhone's.
        let macType: Bool

        init(factor: Double, followsDynamicType: Bool, macType: Bool = false) {
            self.factor = factor
            self.macType = macType
            let size = { (phone: CGFloat) in Self.size(phone, factor: factor, macType: macType) }
            func scaled(
                _ phone: CGFloat,
                _ weight: UIFont.Weight,
                design: UIFontDescriptor.SystemDesign = .rounded,
                relativeTo style: Font.TextStyle
            ) -> Font {
                Self.font(size(phone), weight, design: design, relativeTo: followsDynamicType ? style : nil)
            }
            head1l = scaled(34, .light, relativeTo: .largeTitle)
            head1r = scaled(34, .regular, relativeTo: .largeTitle)
            head1semibold = scaled(34, .semibold, relativeTo: .largeTitle)
            head2 = scaled(20, .regular, relativeTo: .title3)
            head2semibold = scaled(20, .semibold, relativeTo: .title3)
            title1 = scaled(18, .semibold, design: .default, relativeTo: .body)
            title2semibold = scaled(16, .semibold, relativeTo: .callout)
            body1 = scaled(18, .regular, relativeTo: .body)
            body1semibold = scaled(18, .semibold, relativeTo: .body)
            body2 = scaled(16, .regular, relativeTo: .callout)
            body2semibold = scaled(16, .semibold, relativeTo: .callout)
            body3 = scaled(14, .regular, relativeTo: .subheadline)
            body3semibold = scaled(14, .semibold, relativeTo: .subheadline)
            body4 = scaled(12, .regular, relativeTo: .caption)
            sub1 = scaled(11, .regular, relativeTo: .caption2)
            sub2 = scaled(8, .regular, relativeTo: .caption2)
            icon = scaled(20, .regular, relativeTo: .title3)
            if factor == 1, followsDynamicType, !macType {
                systemBody = .body
            } else {
                let body = UIFont.systemFont(ofSize: size(TextScale.phoneBodySize))
                systemBody = Font(followsDynamicType ? UIFontMetrics(forTextStyle: .body).scaledFont(for: body) : body)
            }

            let body1Size = size(18)
            let system = UIFont.systemFont(ofSize: body1Size)
            let rounded = system.fontDescriptor.withDesign(.rounded).map { UIFont(descriptor: $0, size: body1Size) } ?? system
            body1UIFont = followsDynamicType ? UIFontMetrics(forTextStyle: .body).scaledFont(for: rounded) : rounded
        }

        /// A size of the iPhone's scale at this set's: the Mac's in its
        /// place where it applies, by the factor.
        func size(_ phone: CGFloat) -> CGFloat {
            Self.size(phone, factor: factor, macType: macType)
        }

        private static func size(_ phone: CGFloat, factor: Double, macType: Bool) -> CGFloat {
            (macType ? MacType.size(phone) : phone) * factor
        }

        /// SwiftUI has no `system(size:relativeTo:)`, so the system font is
        /// named for `custom(_:size:relativeTo:)`, which scales with the
        /// view's Dynamic Type size. Only a name the system resolves back to
        /// the same face is used (the rounded faces' are; the default
        /// design's `.SFUI-*` names resolve to Times); otherwise the size is
        /// scaled once, by the app's setting at launch. Without a `style`
        /// the size is fixed (the Mac).
        fileprivate static func font(
            _ size: CGFloat,
            _ weight: UIFont.Weight,
            design: UIFontDescriptor.SystemDesign,
            relativeTo style: Font.TextStyle?
        ) -> Font {
            let system = UIFont.systemFont(ofSize: size, weight: weight)
            let descriptor = system.fontDescriptor.withDesign(design) ?? system.fontDescriptor
            let name = UIFont(descriptor: descriptor, size: size).fontName
            guard let style else {
                return .system(size: size, weight: Font.Weight(weight), design: Font.Design(design))
            }
            if design != .default, UIFont(name: name, size: size)?.fontName == name {
                return .custom(name, size: size, relativeTo: style)
            }
            let scaledSize = UIFontMetrics(forTextStyle: style.uiTextStyle).scaledValue(for: size)
            return .system(size: scaledSize, weight: Font.Weight(weight), design: Font.Design(design))
        }
    }

    enum Common {
        static let tabBarHeight: CGFloat = 60
        static let chatInputBottomPadding: CGFloat = 60
    }

    enum Padding {
        static let `default`: CGFloat = 16
        static let medium: CGFloat = 12
        static let small: CGFloat = 8
    }

    enum Spacing {
        static let big: CGFloat = 16
        static let `default`: CGFloat = 12
        static let halfBig: CGFloat = 8
        static let medium: CGFloat = 6
        static let small: CGFloat = 4
    }

    enum CornerRadius {
        static let `default`: CGFloat = 12
        static let medium: CGFloat = 24
        static let big: CGFloat = 32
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
    /// decreased)"), its type `MacType`'s. The one switch for every size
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
        static let barHeight: CGFloat = height + Spacing.small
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
        static let height: CGFloat = isMac ? 46 : 60
        static let fieldHeight: CGFloat = isMac ? 30 : 44
        /// Above and below the field.
        static let verticalPadding: CGFloat = isMac ? 8 : 12
    }

    /// A chat list row (`ChatListRow`); its avatar is `SharedListRowIconSize.chatList`.
    enum ChatList {
        /// Above and below a row's avatar.
        static let rowPadding: CGFloat = isMac ? 6 : 8
        /// The last message's lines: one on the Mac, every row one height,
        /// as anotherim-js's list keeps them.
        static let previewLines = isMac ? 1 : 2
    }

    /// The wide window's rail (`MainRail`).
    enum Rail {
        static let width: CGFloat = isMac ? 80 : 76
        static let iconSize: CGFloat = isMac ? 18 : 20
        static let iconHeight: CGFloat = isMac ? 22 : 26
        /// Above and below an item's icon and title, and between the two.
        static let itemPadding: CGFloat = isMac ? 3 : 4
        static let titleSpacing: CGFloat = isMac ? 2 : 4
    }

    /// A message's bubble (`ChatScreenViewMessage`), anotherim-js's
    /// bubble-styles.ts on the Mac: 7 over the words, 10 beside, 5 under
    /// the time, 2 between a row and the next.
    enum Bubble {
        static let rowPadding: CGFloat = isMac ? 2 : 4
        static let top: CGFloat = isMac ? 7 : 8
        /// Over the words under a sender's name.
        static let topUnderName: CGFloat = 4
        static let side: CGFloat = 10
        /// Between the words and the time.
        static let gap: CGFloat = isMac ? 2 : 6
        static let bottom: CGFloat = isMac ? 5 : 8
    }

    /// The composer's bar (`ChatScreenInputBox`): about 44 high on the Mac,
    /// a thin line under the chat.
    enum Composer {
        /// Above and below the field and buttons.
        static let barPadding: CGFloat = isMac ? 5 : 8
        /// The field's, above and below the words.
        static let fieldPadding: CGFloat = isMac ? 7 : 8
        /// Round a button's glyph.
        static let buttonPadding: CGFloat = isMac ? 7 : 8
        /// The square a button's glyph stands in, whichever glyph it is.
        static let glyphSide: CGFloat = isMac ? 20 : 24
        static let gapAbove: CGFloat = 8
    }
}

private extension Font.TextStyle {
    var uiTextStyle: UIFont.TextStyle {
        switch self {
        case .largeTitle: .largeTitle
        case .title: .title1
        case .title2: .title2
        case .title3: .title3
        case .headline: .headline
        case .subheadline: .subheadline
        case .callout: .callout
        case .footnote: .footnote
        case .caption: .caption1
        case .caption2: .caption2
        default: .body
        }
    }
}

private extension Font.Weight {
    init(_ weight: UIFont.Weight) {
        switch weight {
        case .light: self = .light
        case .semibold: self = .semibold
        case .bold: self = .bold
        default: self = .regular
        }
    }
}

private extension Font.Design {
    init(_ design: UIFontDescriptor.SystemDesign) {
        switch design {
        case .rounded: self = .rounded
        case .monospaced: self = .monospaced
        case .serif: self = .serif
        default: self = .default
        }
    }
}
