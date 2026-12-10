import SwiftUI
import UIKit

/// The accent the reader picked, from anotherim-js's presets (state/accent.ts `ACCENT_PRESETS`) toned down:
/// in the light theme deep enough for words on white and white words on it (4.5:1), in the dark one
/// pastel words (5.5:1) and a dark, greyed fill of the same hue under white words, as telegram's dark
/// tinted theme keeps its own bubble. It is a trait, as the light and dark theme are, so every colour
/// drawn from it follows a new pick at once
enum AppAccent: String, CaseIterable, Identifiable, Sendable {
    case blue
    case teal
    case green
    case amber
    case orange
    case pink
    case purple

    static let defaultsKey = "appearance.accent"

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .blue: String(localized: "Accent.blue", defaultValue: "Blue")
        case .teal: String(localized: "Accent.teal", defaultValue: "Teal")
        case .green: String(localized: "Accent.green", defaultValue: "Green")
        case .amber: String(localized: "Accent.amber", defaultValue: "Amber")
        case .orange: String(localized: "Accent.orange", defaultValue: "Orange")
        case .pink: String(localized: "Accent.pink", defaultValue: "Pink")
        case .purple: String(localized: "Accent.purple", defaultValue: "Purple")
        }
    }

    /// light: words and fills; light bubble: our own bubble; dark: words; dark fill: our bubble and fills;
    /// light ground: the chat's background, the accent a breath over grey, so our bubble stands off it
    struct Tones {
        let light: UInt32
        let lightBubble: UInt32
        let dark: UInt32
        let darkFill: UInt32
        let lightGround: UInt32
    }

    var tones: Tones {
        switch self {
        case .blue: Tones(light: 0x4E76B7, lightBubble: 0xD8E1EF, dark: 0x7C94BB, darkFill: 0x364154, lightGround: 0xEBEEF3)
        case .teal: Tones(light: 0x35827B, lightBubble: 0xD3E4E2, dark: 0x57A8A1, darkFill: 0x365451, lightGround: 0xEAEFEF)
        case .green: Tones(light: 0x37863A, lightBubble: 0xD3E4D4, dark: 0x57A85A, darkFill: 0x365437, lightGround: 0xEAEFEA)
        case .amber: Tones(light: 0x8D733A, lightBubble: 0xE6E0D4, dark: 0xAA915A, darkFill: 0x544A36, lightGround: 0xF0EEEA)
        case .orange: Tones(light: 0x9F6841, lightBubble: 0xEADED5, dark: 0xB48B6E, darkFill: 0x544236, lightGround: 0xF1EDEB)
        case .pink: Tones(light: 0xB85186, lightBubble: 0xEFD9E4, dark: 0xBD7F9F, darkFill: 0x543645, lightGround: 0xF3ECEF)
        case .purple: Tones(light: 0x8163BF, lightBubble: 0xE3DDF1, dark: 0x9C89C2, darkFill: 0x403654, lightGround: 0xEFEDF3)
        }
    }

    /// a colour of the accent in force, one tone in the light theme and another in the dark
    static func color(light: KeyPath<Tones, UInt32>, dark: KeyPath<Tones, UInt32>) -> Color {
        Color(uiColor: UIColor { traits in
            let tones = traits.appAccent.tones
            return UIColor(hex: traits.userInterfaceStyle == .dark ? tones[keyPath: dark] : tones[keyPath: light])
        })
    }

    static func color(light: KeyPath<Tones, UInt32>, darkHex: UInt32) -> Color {
        color(light: light, dark: UIColor(hex: darkHex))
    }

    static func color(light: KeyPath<Tones, UInt32>, dark: UIColor) -> Color {
        Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark ? dark : UIColor(hex: traits.appAccent.tones[keyPath: light])
        })
    }
}

private extension UIColor {
    convenience init(hex: UInt32) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
}

struct AppAccentTrait: UITraitDefinition {
    static let defaultValue = AppAccent.blue
    static let affectsColorAppearance = true
}

extension UITraitCollection {
    var appAccent: AppAccent {
        self[AppAccentTrait.self]
    }
}

extension UIMutableTraits {
    var appAccent: AppAccent {
        get { self[AppAccentTrait.self] }
        set { self[AppAccentTrait.self] = newValue }
    }
}

struct AppAccentKey: EnvironmentKey {
    static let defaultValue = AppAccent.blue
}

extension AppAccentKey: UITraitBridgedEnvironmentKey {
    static func read(from traitCollection: UITraitCollection) -> AppAccent {
        traitCollection.appAccent
    }

    static func write(to mutableTraits: inout UIMutableTraits, value: AppAccent) {
        mutableTraits.appAccent = value
    }
}

extension EnvironmentValues {
    var appAccent: AppAccent {
        get { self[AppAccentKey.self] }
        set { self[AppAccentKey.self] = newValue }
    }
}
