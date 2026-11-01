import SwiftUI

// The app's own colours, from Colors.xcassets (light and dark in each set).
// Text, backgrounds, separators and fills that the system has are the
// system's: .primary, .secondary, .separator, the system backgrounds.
public extension ShapeStyle where Self == Color {
    /// Buttons, links, selection.
    static var accent: Color { Color("accent", bundle: .module) }
    /// Text and symbols on `accent`.
    static var onAccent: Color { Color("onAccent", bundle: .module) }

    static var bubbleOutgoingStart: Color { Color("bubbleOutgoingStart", bundle: .module) }
    static var bubbleOutgoingEnd: Color { Color("bubbleOutgoingEnd", bundle: .module) }
    static var bubbleOutgoingText: Color { Color("bubbleOutgoingText", bundle: .module) }
    static var bubbleIncoming: Color { Color("bubbleIncoming", bundle: .module) }
    static var bubbleIncomingText: Color { Color("bubbleIncomingText", bundle: .module) }
    static var quoteBackground: Color { Color("quoteBackground", bundle: .module) }
    static var systemMessageText: Color { Color("systemMessageText", bundle: .module) }

    static var wallpaperBase: Color { Color("wallpaper/base", bundle: .module) }
    static var wallpaperOverlay: Color { Color("wallpaper/overlay", bundle: .module) }

    static var positive: Color { Color("status/positive", bundle: .module) }
    static var warning: Color { Color("status/warning", bundle: .module) }
    /// Errors; readable as text on the system backgrounds.
    static var negative: Color { Color("status/negative", bundle: .module) }
    static var caution: Color { Color("status/caution", bundle: .module) }
}

public extension ShapeStyle where Self == LinearGradient {
    /// An outgoing bubble's fill.
    static var bubbleOutgoing: LinearGradient {
        LinearGradient(colors: [.bubbleOutgoingStart, .bubbleOutgoingEnd], startPoint: .top, endPoint: .bottom)
    }
}

/// The chat wallpapers' gradient stops, `wallpaper/gradient1…5`.
public enum Wallpaper {
    public static let gradient: [Color] = (1...5).map { Color("wallpaper/gradient\($0)", bundle: .module) }
}

/// An avatar's tone. The order is the one the old UI hashed JIDs into
/// (`SharedStyle.Avatar`): reordering it recolours everyone.
public enum AvatarTone: String, CaseIterable, Sendable {
    case terracotta, amber, olive, moss, fern, teal, steel, indigo, plum, crimson

    /// The circle (dark: deep, light: pale).
    public var fill: Color { Color("avatar/\(rawValue)Fill", bundle: .module) }
    /// Initials on `fill`.
    public var ink: Color { Color("avatar/\(rawValue)Ink", bundle: .module) }
    /// A call screen's background.
    public var background: Color { Color("avatar/\(rawValue)Bg", bundle: .module) }
}

public extension Image {
    /// The another.im mark (welcome, about).
    static let logo = Image("logo", bundle: .module)
}
