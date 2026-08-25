import Foundation

struct AppPrivacySettings: Equatable {
    var deliveryReceipts: Bool
    var typingStatus: Bool
    var callsFromUnknown: Bool

    static func load(from defaults: UserDefaults = .standard) -> AppPrivacySettings {
        AppPrivacySettings(
            deliveryReceipts: bool(
                forKey: Keys.deliveryReceipts,
                defaultValue: true,
                defaults: defaults
            ),
            typingStatus: bool(
                forKey: Keys.typingStatus,
                defaultValue: true,
                defaults: defaults
            ),
            callsFromUnknown: bool(
                forKey: Keys.callsFromUnknown,
                defaultValue: true,
                defaults: defaults
            )
        )
    }

    func save(to defaults: UserDefaults = .standard) {
        defaults.set(deliveryReceipts, forKey: Keys.deliveryReceipts)
        defaults.set(typingStatus, forKey: Keys.typingStatus)
        defaults.set(callsFromUnknown, forKey: Keys.callsFromUnknown)
    }
}

private extension AppPrivacySettings {
    enum Keys {
        static let deliveryReceipts = "deliveryReceipts"
        static let typingStatus = "typingStatus"
        static let callsFromUnknown = "callsFromUnknown"
    }

    static func bool(
        forKey key: String,
        defaultValue: Bool,
        defaults: UserDefaults
    ) -> Bool {
        guard defaults.object(forKey: key) != nil else { return defaultValue }
        return defaults.bool(forKey: key)
    }
}
