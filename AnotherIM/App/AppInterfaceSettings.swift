import Foundation
import SwiftUI
import UIKit

enum AppAppearance: String, CaseIterable, Identifiable {
    /// This device's own, as anotherim-js keeps the theme pick in the browser.
    static let defaultsKey = "AppAppearance"

    case system
    case light
    case dark

    var id: String {
        rawValue
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system:
            nil

        case .light:
            .light

        case .dark:
            .dark
        }
    }

    var title: String {
        switch self {
        case .system:
            String(localized: .preferencesInterfaceAppearanceOptionsSystem)

        case .light:
            String(localized: .preferencesInterfaceAppearanceOptionsLight)

        case .dark:
            String(localized: .preferencesInterfaceAppearanceOptionsDark)
        }
    }
}

struct AppInterfaceSettings: Equatable {
    var chatAutofocus: Bool
    /// The text size, a step of `TextScale.steps` over the platform's own.
    var textSize: Double

    static func load(from defaults: UserDefaults = .standard) -> AppInterfaceSettings {
        AppInterfaceSettings(
            // On by default where a hardware keyboard is the rule (the Mac,
            // an iPad), as a desktop messenger's field takes the keys when a
            // chat opens (the user, 2026-11-12); off on the iPhone, where it
            // would pop the keyboard over the chat.
            chatAutofocus: AppSettingsDefaults.value(
                forKey: Keys.chatAutofocus,
                defaultValue: UIDevice.current.userInterfaceIdiom != .phone,
                defaults: defaults
            ),
            textSize: TextScale.stored(in: defaults)
        )
    }

    func save(to defaults: UserDefaults = .standard) {
        defaults.set(chatAutofocus, forKey: Keys.chatAutofocus)
        defaults.set(textSize, forKey: TextScale.defaultsKey)
    }
}

private extension AppInterfaceSettings {
    enum Keys {
        static let chatAutofocus = "chatAutofocusAllowed"
    }
}
