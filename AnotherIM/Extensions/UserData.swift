import UIKit

actor UserData {
    // MARK: - Chats

    actor Chats {
        actor List {
            @DefaultsStorage(key: "pinnedChats", defaultValue: [:])
            static var pinnedChats: [String: Set<String>]

            @DefaultsStorage(key: "mutedChats", defaultValue: [:])
            static var mutedChats: [String: Set<String>]

            @DefaultsStorage(key: "unsecuredChats", defaultValue: [:])
            static var unsecuredChats: [String: Set<String>]
        }
    }

    // MARK: - Settings

    actor General {
        actor Security {
            @DefaultsStorage(key: "encryptionEnabled", defaultValue: true)
            static var encryptionEnabled: Bool

            @DefaultsStorage(key: "dnssecEnabled", defaultValue: false)
            static var dnssecEnabled: Bool

            @DefaultsStorage(key: "p2pEnabled", defaultValue: true)
            static var p2pEnabled: Bool

            @DefaultsStorage(key: "messageRetractionEnabled", defaultValue: false)
            static var messageRetractionEnabled: Bool

            @DefaultsStorage(key: "messageRetractionTime", defaultValue: MessageRetraction._1day)
            static var messageRetractionTime: MessageRetraction

            @DefaultsStorage(key: "screenshotProtectionEnabled", defaultValue: false)
            static var screenshotProtectionEnabled: Bool
        }

        actor Privacy {
            @DefaultsStorage(key: "deliveryReceipts", defaultValue: true)
            static var deliveryReceipts: Bool

            @DefaultsStorage(key: "readReceipts", defaultValue: true)
            static var readReceipts: Bool

            @DefaultsStorage(key: "typingStatus", defaultValue: true)
            static var typingStatus: Bool

            @DefaultsStorage(key: "onlineStatus", defaultValue: true)
            static var onlineStatus: Bool

            @DefaultsStorage(key: "messagesFromUnknown", defaultValue: true)
            static var messagesFromUnknown: Bool

            @DefaultsStorage(key: "callsFromUnknown", defaultValue: true)
            static var callsFromUnknown: Bool

            @DefaultsStorage(key: "shareSoftwareVersion", defaultValue: true)
            static var shareSoftwareVersion: Bool

            @DefaultsStorage(key: "useFallbackServers", defaultValue: true)
            static var useFallbackServers: Bool
        }
    }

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
