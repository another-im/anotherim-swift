import UIKit

enum UserData {
    // MARK: - Chats

    enum Chats {
        enum List {
            static var pinnedChats: [String: Set<String>] {
                get { defaultsGet(key: "pinnedChats", defaultValue: [:]) }
                set { defaultsSet(key: "pinnedChats", value: newValue) }
            }

            static var mutedChats: [String: Set<String>] {
                get { defaultsGet(key: "mutedChats", defaultValue: [:]) }
                set { defaultsSet(key: "mutedChats", value: newValue) }
            }

            static var unsecuredChats: [String: Set<String>] {
                get { defaultsGet(key: "unsecuredChats", defaultValue: [:]) }
                set { defaultsSet(key: "unsecuredChats", value: newValue) }
            }
        }
    }

    // MARK: - Push

    enum Push {
        static var regularApnsTokenHex: String? {
            get { defaultsGet(key: "push.regularApnsTokenHex", defaultValue: nil) }
            set { defaultsSet(key: "push.regularApnsTokenHex", value: newValue) }
        }
    }

    // MARK: - Settings

    enum General {
        enum Security {
            static var encryptionEnabled: Bool {
                get { defaultsGet(key: "encryptionEnabled", defaultValue: true) }
                set { defaultsSet(key: "encryptionEnabled", value: newValue) }
            }

            static var dnssecEnabled: Bool {
                get { defaultsGet(key: "dnssecEnabled", defaultValue: false) }
                set { defaultsSet(key: "dnssecEnabled", value: newValue) }
            }

            static var p2pEnabled: Bool {
                get { defaultsGet(key: "p2pEnabled", defaultValue: true) }
                set { defaultsSet(key: "p2pEnabled", value: newValue) }
            }

            static var messageRetractionEnabled: Bool {
                get { defaultsGet(key: "messageRetractionEnabled", defaultValue: false) }
                set { defaultsSet(key: "messageRetractionEnabled", value: newValue) }
            }

            static var messageRetractionTime: MessageRetraction {
                get { defaultsGet(
                    key: "messageRetractionTime",
                    defaultValue: MessageRetraction._1day
                ) }
                set { defaultsSet(key: "messageRetractionTime", value: newValue) }
            }

            static var screenshotProtectionEnabled: Bool {
                get { defaultsGet(key: "screenshotProtectionEnabled", defaultValue: false) }
                set { defaultsSet(key: "screenshotProtectionEnabled", value: newValue) }
            }
        }

        enum Privacy {
            static var deliveryReceipts: Bool {
                get { defaultsGet(key: "deliveryReceipts", defaultValue: true) }
                set { defaultsSet(key: "deliveryReceipts", value: newValue) }
            }

            static var readReceipts: Bool {
                get { defaultsGet(key: "readReceipts", defaultValue: true) }
                set { defaultsSet(key: "readReceipts", value: newValue) }
            }

            static var typingStatus: Bool {
                get { defaultsGet(key: "typingStatus", defaultValue: true) }
                set { defaultsSet(key: "typingStatus", value: newValue) }
            }

            static var onlineStatus: Bool {
                get { defaultsGet(key: "onlineStatus", defaultValue: true) }
                set { defaultsSet(key: "onlineStatus", value: newValue) }
            }

            static var messagesFromUnknown: Bool {
                get { defaultsGet(key: "messagesFromUnknown", defaultValue: true) }
                set { defaultsSet(key: "messagesFromUnknown", value: newValue) }
            }

            static var callsFromUnknown: Bool {
                get { defaultsGet(key: "callsFromUnknown", defaultValue: true) }
                set { defaultsSet(key: "callsFromUnknown", value: newValue) }
            }

            static var shareSoftwareVersion: Bool {
                get { defaultsGet(key: "shareSoftwareVersion", defaultValue: true) }
                set { defaultsSet(key: "shareSoftwareVersion", value: newValue) }
            }

            static var useFallbackServers: Bool {
                get { defaultsGet(key: "useFallbackServers", defaultValue: true) }
                set { defaultsSet(key: "useFallbackServers", value: newValue) }
            }
        }
    }

    enum Preferences {
        enum Interface {
            static var linkPreviewAllowed: Bool {
                get { defaultsGet(key: "linkPreviewAllowed", defaultValue: true) }
                set { defaultsSet(key: "linkPreviewAllowed", value: newValue) }
            }

            static var openLinkInSafari: Bool {
                get { defaultsGet(key: "openLinkInSafari", defaultValue: false) }
                set { defaultsSet(key: "openLinkInSafari", value: newValue) }
            }

            static var chatAutofocusAllowed: Bool {
                get { defaultsGet(key: "chatAutofocusAllowed", defaultValue: false) }
                set { defaultsSet(key: "chatAutofocusAllowed", value: newValue) }
            }
        }

        enum Notifications {
            static var allowNotifications: Bool {
                get { defaultsGet(key: "allowNotifications", defaultValue: false) }
                set { defaultsSet(key: "allowNotifications", value: newValue) }
            }

            static var notificationPreview: NotificationPreview {
                get { defaultsGet(key: "notificationPreview", defaultValue: .nameAndMessage) }
                set { defaultsSet(key: "notificationPreview", value: newValue) }
            }
        }

        enum Attachments {
            static var mediaAutodownload: Bool {
                get { defaultsGet(key: "mediaAutodownload", defaultValue: true) }
                set { defaultsSet(key: "mediaAutodownload", value: newValue) }
            }

            static var accessMediaFromFiles: Bool {
                get { defaultsGet(key: "accessMediaFromFiles", defaultValue: true) }
                set { defaultsSet(key: "accessMediaFromFiles", value: newValue) }
            }

            static var fileLimitForWifi: Int {
                get { defaultsGet(key: "fileLimitForWifi", defaultValue: 32) }
                set { defaultsSet(key: "fileLimitForWifi", value: newValue) }
            }

            static var fileLimitForMobileData: Int {
                get { defaultsGet(key: "fileLimitForMobileData", defaultValue: 5) }
                set { defaultsSet(key: "fileLimitForMobileData", value: newValue) }
            }

            static var sendOriginalImages: Bool {
                get { defaultsGet(key: "sendOriginalImages", defaultValue: false) }
                set { defaultsSet(key: "sendOriginalImages", value: newValue) }
            }

            static var jpegQuality: Int {
                get { defaultsGet(key: "jpegQuality", defaultValue: 50) }
                set { defaultsSet(key: "jpegQuality", value: newValue) }
            }
        }
    }
}

// MARK: - Defaults helpers

private func defaultsGet<T: Codable>(key: String, defaultValue: T) -> T {
    guard let data = UserDefaults.standard.object(forKey: key) as? Data else {
        return UserDefaults.standard.object(forKey: key) as? T ?? defaultValue
    }

    let value = data.decode(as: T.self)
    return value ?? defaultValue
}

private func defaultsSet<T: Codable>(key: String, value: T) {
    if let data = value.encode() {
        UserDefaults.standard.set(data, forKey: key)
    } else if let optional = value as? OptionalProtocol, optional.isNil() {
        UserDefaults.standard.removeObject(forKey: key)
    } else {
        UserDefaults.standard.set(value, forKey: key)
    }

    UserDefaults.standard.synchronize()
}

private protocol OptionalProtocol {
    func isNil() -> Bool
}

extension Optional: OptionalProtocol {
    func isNil() -> Bool {
        self == nil
    }
}
