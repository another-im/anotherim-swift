import SwiftUI
import UIKit

enum SharedStyle {
    enum Colors {
        enum Avatar {
            static let amberFill = Color(.Avatar.amberFill)
            static let amberInk = Color(.Avatar.amberInk)
            static let crimsonFill = Color(.Avatar.crimsonFill)
            static let crimsonInk = Color(.Avatar.crimsonInk)
            static let fernFill = Color(.Avatar.fernFill)
            static let fernInk = Color(.Avatar.fernInk)
            static let indigoFill = Color(.Avatar.indigoFill)
            static let indigoInk = Color(.Avatar.indigoInk)
            static let mossFill = Color(.Avatar.mossFill)
            static let mossInk = Color(.Avatar.mossInk)
            static let oliveFill = Color(.Avatar.oliveFill)
            static let oliveInk = Color(.Avatar.oliveInk)
            static let plumFill = Color(.Avatar.plumFill)
            static let plumInk = Color(.Avatar.plumInk)
            static let steelFill = Color(.Avatar.steelFill)
            static let steelInk = Color(.Avatar.steelInk)
            static let tealFill = Color(.Avatar.tealFill)
            static let tealInk = Color(.Avatar.tealInk)
            static let terracottaFill = Color(.Avatar.terracottaFill)
            static let terracottaInk = Color(.Avatar.terracottaInk)
        }

        enum Background {
            static let dark = Color(.Material.Background.dark)
            static let light = Color(.Material.Background.light)
        }

        enum Call {
            enum Background {
                static let amber = Color(.Call.Background.amber)
                static let crimson = Color(.Call.Background.crimson)
                static let fern = Color(.Call.Background.fern)
                static let indigo = Color(.Call.Background.indigo)
                static let moss = Color(.Call.Background.moss)
                static let olive = Color(.Call.Background.olive)
                static let plum = Color(.Call.Background.plum)
                static let steel = Color(.Call.Background.steel)
                static let teal = Color(.Call.Background.teal)
                static let terracotta = Color(.Call.Background.terracotta)
            }

            static let secondaryControl = Color(.Call.secondaryControl)
        }

        enum Chat {
            static let attachmentAttr = Color(.Material.Chat.attachmentAttr)
            static let inbound = Color(.Material.Chat.inbound)
            static let inboundAttr = Color(.Material.Chat.inboundAttr)
            static let outboundAttr = Color(.Material.Chat.outboundAttr)
            static let outboundEndGradient = Color(.Material.Chat.outboundEndGradient)
            static let outboundStartGradient = Color(.Material.Chat.outboundStartGradient)
            static let systemText = Color(.Material.Chat.systemText)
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
        }

        enum Sunsetberry {
            static let apricot = Color(.Sunsetberry.apricot)
            static let berrypink = Color(.Sunsetberry.berrypink)
            static let honeygold = Color(.Sunsetberry.honeygold)
            static let lavender = Color(.Sunsetberry.lavender)
            static let orchid = Color(.Sunsetberry.orchid)
            static let rosered = Color(.Sunsetberry.rosered)
            static let sage = Color(.Sunsetberry.sage)
            static let steelblue = Color(.Sunsetberry.steelblue)
            static let teal = Color(.Sunsetberry.teal)
            static let terracotta = Color(.Sunsetberry.terracotta)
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

    enum Fonts {
        static let head1l = Font.system(size: 34, weight: .light, design: .rounded)
        static let head1r = Font.system(size: 34, weight: .regular, design: .rounded)
        static let head1semibold = Font.system(size: 34, weight: .semibold, design: .rounded)
        static let head2 = Font.system(size: 20, weight: .regular, design: .rounded)
        static let head2semibold = Font.system(size: 20, weight: .semibold, design: .rounded)
        static let title1 = Font.system(size: 18, weight: .semibold, design: .default)
        static let title2semibold = Font.system(size: 16, weight: .semibold, design: .rounded)
        static let body1 = Font.system(size: 18, weight: .regular, design: .rounded)
        static let body1semibold = Font.system(size: 18, weight: .semibold, design: .rounded)
        static let body2 = Font.system(size: 16, weight: .regular, design: .rounded)
        static let body2semibold = Font.system(size: 16, weight: .semibold, design: .rounded)
        static let body3 = Font.system(size: 14, weight: .regular, design: .rounded)
        static let body3semibold = Font.system(size: 14, weight: .semibold, design: .rounded)
        static let body4 = Font.system(size: 12, weight: .regular, design: .rounded)
        static let sub1 = Font.system(size: 11, weight: .regular, design: .rounded)
        static let sub2 = Font.system(size: 8, weight: .regular, design: .rounded)
        static let icon = Font.system(size: 20, weight: .regular, design: .rounded)
    }

    enum UIFonts {
        static let sub1: UIFont = {
            let descriptor = UIFontDescriptor.preferredFontDescriptor(withTextStyle: .footnote).withDesign(.rounded) ?? UIFontDescriptor.preferredFontDescriptor(withTextStyle: .footnote)
            return UIFont(descriptor: descriptor.withSize(10), size: 0)
        }()
    }

    enum Common {
        static let tabBarHeight: CGFloat = 60
        static let chatInputBottomPadding: CGFloat = 60
    }

    enum TopBar {
        static let height: CGFloat = 52
        static let actionsHeight: CGFloat = 44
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
