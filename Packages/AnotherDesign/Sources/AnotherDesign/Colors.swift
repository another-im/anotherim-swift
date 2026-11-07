import SwiftUI

// The app's own colours, from Colors.xcassets (light and dark in each set).
// Text, backgrounds, separators and fills that the system has are the
// system's: .primary, .secondary, .separator, the system backgrounds.
public extension ShapeStyle where Self == Color {
    /// Buttons, links, selection: the indigo, or the one picked in Appearance.
    static var accent: Color { AccentChoice.current.color }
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

    /// Symbols, not text: too light to read on the system backgrounds.
    static var positive: Color { Color("status/positive", bundle: .module) }
    /// A green that white text and symbols read on: the call bar, Accept.
    static var positiveFill: Color { Color("status/positiveFill", bundle: .module) }
    /// Symbols, not text: too light to read on the system backgrounds.
    static var warning: Color { Color("status/warning", bundle: .module) }
    /// Errors; readable as text on the system backgrounds.
    static var negative: Color { Color("status/negative", bundle: .module) }
    static var caution: Color { Color("status/caution", bundle: .module) }
}

/// The accent the user picks in Appearance: the indigo (the default) or one
/// of a few others, each a light and a dark that white words read on.
public enum AccentChoice: String, CaseIterable, Sendable {
    case indigo, blue, teal, green, orange, pink, purple

    /// Where the pick is kept (`@AppStorage`); the root redraws on its change.
    public static let storageKey = "accentColor"

    public static var current: AccentChoice {
        UserDefaults.standard.string(forKey: storageKey).flatMap(AccentChoice.init) ?? .indigo
    }

    public var color: Color {
        switch self {
        case .indigo: Color("accent", bundle: .module)
        case .blue: Self.adaptive(light: 0x0A66D8, dark: 0x4C8EF0)
        case .teal: Self.adaptive(light: 0x00787F, dark: 0x1E9AA2)
        case .green: Self.adaptive(light: 0x1E7D36, dark: 0x2E9E4C)
        case .orange: Self.adaptive(light: 0xB34A00, dark: 0xD8661A)
        case .pink: Self.adaptive(light: 0xC2185B, dark: 0xE0457B)
        case .purple: Self.adaptive(light: 0x7B2CBF, dark: 0x9A5BDD)
        }
    }

    private static func adaptive(light: UInt32, dark: UInt32) -> Color {
        func rgb(_ hex: UInt32) -> (Double, Double, Double) {
            (Double(hex >> 16 & 0xFF) / 255, Double(hex >> 8 & 0xFF) / 255, Double(hex & 0xFF) / 255)
        }
        let (lr, lg, lb) = rgb(light), (dr, dg, db) = rgb(dark)
        #if canImport(UIKit)
        return Color(UIColor { traits in
            traits.userInterfaceStyle == .dark ? UIColor(red: dr, green: dg, blue: db, alpha: 1) : UIColor(red: lr, green: lg, blue: lb, alpha: 1)
        })
        #else
        return Color(NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor(red: dr, green: dg, blue: db, alpha: 1) : NSColor(red: lr, green: lg, blue: lb, alpha: 1)
        })
        #endif
    }
}

public extension View {
    /// The accent as the tint, redrawn when the pick in Appearance changes.
    func accentTint() -> some View { modifier(AccentTint()) }
}

private struct AccentTint: ViewModifier {
    @AppStorage(AccentChoice.storageKey) private var accent = AccentChoice.indigo

    func body(content: Content) -> some View { content.tint(accent.color) }
}

public extension ShapeStyle where Self == LinearGradient {
    /// An outgoing bubble's fill.
    static var bubbleOutgoing: LinearGradient {
        LinearGradient(colors: [.bubbleOutgoingStart, .bubbleOutgoingEnd], startPoint: .top, endPoint: .bottom)
    }
}

/// What is behind a chat: the base colour, the gradient, or the gradient
/// with doodles over it (the default, as messengers have it).
public enum Wallpaper: String, CaseIterable, Sendable {
    case pattern, gradient, plain

    /// The gradient's stops, `wallpaper/gradient1…5`.
    public static let stops: [Color] = (1...5).map { Color("wallpaper/gradient\($0)", bundle: .module) }
    /// Where the chosen one is kept (`@AppStorage`): the settings write it,
    /// the chats and their list read it. A key of its own since the
    /// pattern came (`chatWallpaper` held Plain or Gradient, the pattern's
    /// absence rather than a choice against it), so everyone starts on it.
    public static let storageKey = "chatWallpaperStyle"
    /// Before anyone has chosen.
    public static let standard = Wallpaper.pattern
}

/// What is behind a conversation, an empty screen or the lock: `Wallpaper`.
public struct WallpaperBackground: View {
    let wallpaper: Wallpaper

    public init(_ wallpaper: Wallpaper) {
        self.wallpaper = wallpaper
    }

    public var body: some View {
        switch wallpaper {
        case .plain:
            Color.wallpaperBase

        case .gradient:
            gradient

        case .pattern:
            gradient.overlay(Doodles())
        }
    }

    private var gradient: some View {
        LinearGradient(colors: Wallpaper.stops, startPoint: .topLeading, endPoint: .bottomTrailing)
            .overlay(Color.wallpaperOverlay)
    }
}

/// The pattern's doodles: line symbols in staggered rows, each turned its
/// own way, faint in the text colour. Drawn, not a picture: the theme's
/// colour on either platform, and nothing to license.
struct Doodles: View {
    private static let symbols = [
        "bubble.left", "paperplane", "heart", "camera", "music.note", "star", "phone",
        "face.smiling", "leaf", "envelope", "moon", "cloud", "bell", "mic", "globe", "gift"
    ]
    /// Turns in degrees, picked through by position so the rows do not repeat in step.
    private static let turns: [Double] = [-18, 12, -6, 24, 0, -24, 8, 16, -12, 4]
    private static let cell: CGFloat = 64

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Canvas { context, size in
            let glyphs = Self.symbols.indices.compactMap { context.resolveSymbol(id: $0) }
            guard !glyphs.isEmpty else { return }
            context.opacity = scheme == .dark ? 0.09 : 0.07
            let rows = Int(size.height / Self.cell) + 2
            let columns = Int(size.width / Self.cell) + 2
            for row in 0..<rows {
                for column in 0..<columns {
                    let index = row * 7 + column * 3
                    let shift = row.isMultiple(of: 2) ? 0 : Self.cell / 2
                    var cell = context
                    cell.translateBy(x: CGFloat(column) * Self.cell + shift, y: CGFloat(row) * Self.cell)
                    cell.rotate(by: .degrees(Self.turns[index % Self.turns.count]))
                    cell.draw(glyphs[index % glyphs.count], at: .zero)
                }
            }
        } symbols: {
            ForEach(Self.symbols.indices, id: \.self) { index in
                Image(systemName: Self.symbols[index])
                    .font(.system(size: 22, weight: .light))
                    .foregroundStyle(.primary)
                    .tag(index)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// An avatar's tone. The order is the one JIDs have always hashed into
/// (`avatarIndex`): reordering it recolours everyone.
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

/// A switch in the system's green whatever the tint around it: the accent
/// is for actions, and an iPhone's switch that is on reads green.
public struct SystemSwitchStyle: ToggleStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        Toggle(configuration).toggleStyle(.switch).tint(.green)
    }
}

public extension ToggleStyle where Self == SystemSwitchStyle {
    static var systemSwitch: SystemSwitchStyle { SystemSwitchStyle() }
}
