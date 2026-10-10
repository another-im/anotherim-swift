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
            static let quoteBg = Color(.Material.Chat.quoteBg)
            /// Signal Desktop's outgoing blue, the same in both themes (ChatPaneStyle.desktop).
            static let deskOutbound = Color(.Material.Chat.deskOutbound)
            /// Signal Desktop's incoming grey.
            static let deskInbound = Color(.Material.Chat.deskInbound)
            /// The desk composer's pill field, a step off the pane.
            static let deskField = Color(.Material.Chat.deskField)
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
            static let active = Color(.Material.Elements.active)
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

    /// What the platform draws with. Mac Catalyst draws this iPad app at
    /// 77% ("Scaled to match iPad"), so on the Mac a size anotherim-js
    /// gives in CSS pixels is `web(px)` points to come out the same on the
    /// screen; on an iPhone or iPad a pixel is a point. Which layout is on
    /// screen is AppLayout's, not this.
    enum Platform {
        #if targetEnvironment(macCatalyst)
            static let isMac = true
        #else
            static let isMac = false
        #endif

        /// What one of this app's points is in the window's (AppKit's) points.
        static let scale: CGFloat = isMac ? 0.77 : 1

        /// anotherim-js's CSS pixels in this app's points.
        static func web(_ pixels: CGFloat) -> CGFloat {
            (pixels / scale).rounded()
        }

        /// The iOS value, or anotherim-js's pixels on the Mac.
        static func pick(_ ios: CGFloat, mac pixels: CGFloat) -> CGFloat {
            isMac ? web(pixels) : ios
        }
    }

    /// SF Pro, the system's own face, everywhere, at anotherim-js's sizes
    /// (theme.css `--font` and `--font-size`: 16 large, 14 body, 12 small,
    /// 11 tiny): a web pixel is a point on an iPhone or iPad, and `web(px)`
    /// points on the Mac, where Catalyst draws at 77% (the user, 2026-10-10:
    /// "system beautiful apple fonts in UI like in JS client", then "iPad
    /// build looks like horror because of fonts"). Nothing under 10 points.
    enum Fonts {
        /// The face every token is drawn in; for a `Font.system(size:design:)` of a caller's own.
        static let design: Font.Design = .default

        /// A token: anotherim-js's pixels, SF Pro.
        private static func web(_ pixels: CGFloat, _ weight: Font.Weight = .regular) -> Font {
            Font.system(size: Platform.web(pixels), weight: weight, design: design)
        }

        /// The sign-in screen's title: larger than any header, under a phone's large title.
        static let display = web(26, .bold)
        static let head1l = Font.system(size: Platform.isMac ? 34 : 28, weight: .light, design: design)
        static let head1r = Font.system(size: Platform.isMac ? 34 : 28, weight: .regular, design: design)
        static let head1semibold = web(22, .semibold)
        static let head2 = web(16)
        static let head2semibold = web(16, .semibold)
        static let title1 = web(16, .semibold)
        static let title2semibold = web(14, .semibold)
        static let body1 = web(14)
        static let body1semibold = web(14, .semibold)
        static let body2 = web(14)
        static let body2semibold = web(14, .semibold)
        static let body3 = web(12)
        static let body3semibold = web(12, .semibold)
        static let body4 = web(11)
        static let sub1 = web(11)
        /// The web's 8 px on the Mac; 10 points, not 8, on a phone.
        static let sub2 = Font.system(size: Platform.isMac ? Platform.web(8) : 10, weight: .regular, design: design)
        static let icon = web(18)
        /// A PIN pad's digit (pin-pad.ts: 24 px in a 64 px key).
        static let numeral = web(24, .medium)

        /// SF Symbols drawn at a size of their own, in points on every
        /// platform: their frames are fixed points too, so these do not
        /// follow the web's pixels.
        enum Glyph {
            /// A tab bar item.
            static let tab = Font.system(size: 24, weight: .light, design: design)
            /// The count on an unread badge.
            static let badge = Font.system(size: 11, weight: .bold, design: design)
            /// The words under a call's reaction.
            static let caption = Font.system(size: 10, weight: .regular, design: design)
            /// A row's trailing action (the calls list's call-again).
            static let rowAction = Font.system(size: 17, weight: .semibold, design: design)
            /// A call's 58 pt control (mute, camera, speaker).
            static let callControl = Font.system(size: 22, weight: .semibold, design: design)
            /// A call's 74 pt action (answer, decline, hang up).
            static let callAction = Font.system(size: 26, weight: .medium, design: design)
            /// A notice's symbol over its words (no camera).
            static let notice = Font.system(size: 36, weight: .light, design: design)
            /// A sheet's symbol over its title.
            static let hero = Font.system(size: 44, weight: .light, design: design)
            /// A missing photo in a 112 pt circle.
            static let avatarPlaceholder = Font.system(size: 56, weight: .light, design: design)
        }
    }

    enum UIFonts {
        static let sub1: UIFont = {
            let descriptor = UIFontDescriptor.preferredFontDescriptor(withTextStyle: .footnote)
            return UIFont(descriptor: descriptor.withSize(Platform.web(11)), size: 0)
        }()
    }

    enum Common {
        static let tabBarHeight: CGFloat = 60
        static let chatInputBottomPadding: CGFloat = 60
    }

    enum TopBar {
        /// The web's `--header-height` on the Mac, the traffic lights' row.
        static let height: CGFloat = Platform.pick(52, mac: 52)
        static let actionsHeight: CGFloat = 44
        /// The web's `--gutter` at a bar's ends on the Mac.
        static let gutter: CGFloat = Platform.pick(16, mac: 16)
    }

    enum SearchBar {
        static let height: CGFloat = 60
        static let fieldHeight: CGFloat = 44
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
