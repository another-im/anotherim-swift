import Foundation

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
