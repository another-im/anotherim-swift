import UIKit

actor UserData {
    // MARK: - Settings

    actor Preferences {
        actor Interface {
            @DefaultsStorage(key: "linkPreviewAllowed", defaultValue: true)
            static var linkPreviewAllowed: Bool

            @DefaultsStorage(key: "openLinkInSafari", defaultValue: false)
            static var openLinkInSafari: Bool

            @DefaultsStorage(key: "chatAutofocusAllowed", defaultValue: true)
            static var chatAutofocusAllowed: Bool
        }

        actor Notifications {
            @DefaultsStorage(key: "allowNotifications", defaultValue: false)
            static var allowNotifications: Bool

            @DefaultsStorage(key: "notificationPreview", defaultValue: .nameAndMessage)
            static var notificationPreview: NotificationPreview
        }

        actor Attachments {
            @DefaultsStorage(key: "mediaAutodownload", defaultValue: true)
            static var mediaAutodownload: Bool

            @DefaultsStorage(key: "accessMediaFromFiles", defaultValue: true)
            static var accessMediaFromFiles: Bool

            @DefaultsStorage(key: "fileLimitForWifi", defaultValue: 32)
            static var fileLimitForWifi: Int

            @DefaultsStorage(key: "fileLimitForMobileData", defaultValue: 5)
            static var fileLimitForMobileData: Int

            @DefaultsStorage(key: "sendOriginalImages", defaultValue: false)
            static var sendOriginalImages: Bool

            @DefaultsStorage(key: "jpegQuality", defaultValue: 50)
            static var jpegQuality: Int
        }
    }
}

// MARK: - Wrapper

@propertyWrapper
struct DefaultsStorage<T: Codable> {
    private let key: String
    private let defaultValue: T

    init(key: String, defaultValue: T) {
        self.key = key
        self.defaultValue = defaultValue
    }

    var wrappedValue: T {
        get {
            guard let data = UserDefaults.standard.object(forKey: key) as? Data else {
                return UserDefaults.standard.object(forKey: key) as? T ?? defaultValue
            }

            let value = data.decode(as: T.self)
            return value ?? defaultValue
        }
        set {
            if let data = newValue.encode() {
                UserDefaults.standard.set(data, forKey: key)
            } else {
                if let value = newValue as? OptionalProtocol, value.isNil() {
                    UserDefaults.standard.removeObject(forKey: key)
                } else {
                    UserDefaults.standard.set(newValue, forKey: key)
                }
            }
            UserDefaults.standard.synchronize()
        }
    }
}

private protocol OptionalProtocol {
    func isNil() -> Bool
}

extension Optional: OptionalProtocol {
    func isNil() -> Bool {
        self == nil
    }
}
