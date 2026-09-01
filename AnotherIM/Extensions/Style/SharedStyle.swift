import SwiftUI
import UIKit

enum SharedStyle {
    enum Colors {
        enum Background {
            static let dark = Color(.Material.Background.dark)
            static let light = Color(.Material.Background.light)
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
