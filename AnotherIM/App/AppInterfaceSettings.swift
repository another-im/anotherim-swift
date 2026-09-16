import Foundation
import SwiftUI

enum AppAppearance: String, CaseIterable, Identifiable {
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

    static func load(from defaults: UserDefaults = .standard) -> AppInterfaceSettings {
        AppInterfaceSettings(
            chatAutofocus: AppSettingsDefaults.value(
                forKey: Keys.chatAutofocus,
                defaultValue: false,
                defaults: defaults
            )
        )
    }

    func save(to defaults: UserDefaults = .standard) {
        defaults.set(chatAutofocus, forKey: Keys.chatAutofocus)
    }
}

private extension AppInterfaceSettings {
    enum Keys {
        static let chatAutofocus = "chatAutofocusAllowed"
    }
}
