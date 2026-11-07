import Foundation

struct AppPrivacySettings: Equatable {
    var deliveryReceipts: Bool
    var typingStatus: Bool
    var callsFromUnknown: Bool
    var messagesFromUnknown: Bool
    /// libtacky's `link_previews`: `never`, `sender` or `always`.
    var linkPreviews = "sender"

    static func load(from defaults: UserDefaults = .standard) -> AppPrivacySettings {
        AppPrivacySettings(
            deliveryReceipts: AppSettingsDefaults.value(
                forKey: Keys.deliveryReceipts,
                defaultValue: true,
                defaults: defaults
            ),
            typingStatus: AppSettingsDefaults.value(
                forKey: Keys.typingStatus,
                defaultValue: true,
                defaults: defaults
            ),
            callsFromUnknown: AppSettingsDefaults.value(
                forKey: Keys.callsFromUnknown,
                defaultValue: true,
                defaults: defaults
            ),
            messagesFromUnknown: AppSettingsDefaults.value(
                forKey: Keys.messagesFromUnknown,
                defaultValue: true,
                defaults: defaults
            ),
            linkPreviews: AppSettingsDefaults.value(forKey: Keys.linkPreviews, defaultValue: "sender", defaults: defaults)
        )
    }

    func save(to defaults: UserDefaults = .standard) {
        defaults.set(deliveryReceipts, forKey: Keys.deliveryReceipts)
        defaults.set(typingStatus, forKey: Keys.typingStatus)
        defaults.set(callsFromUnknown, forKey: Keys.callsFromUnknown)
        defaults.set(messagesFromUnknown, forKey: Keys.messagesFromUnknown)
        defaults.set(linkPreviews, forKey: Keys.linkPreviews)
    }
}

private extension AppPrivacySettings {
    enum Keys {
        static let deliveryReceipts = "deliveryReceipts"
        static let typingStatus = "typingStatus"
        static let callsFromUnknown = "callsFromUnknown"
        static let messagesFromUnknown = "messagesFromUnknown"
        static let linkPreviews = "linkPreviews"
    }
}
