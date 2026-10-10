#if DEBUG
    import Foundation

    enum AppPushDiagnosticsChannel {
        case regular
        case voIP
    }

    struct AppPushDiagnosticsStoredSnapshot {
        let regularRegistration: String
        let voIPRegistration: String
        let regularPush: String
        let regularDecrypt: String
        let voIPPush: String
        let voIPDecrypt: String
        let voIPCallKit: String
        let voIPJMI: String
        let wake: String
    }

    enum AppPushDiagnosticsStore {
        private enum Key {
            static let regularRegistration = "push-diagnostics.regular-registration"
            static let voIPRegistration = "push-diagnostics.voip-registration"
            static let regularPush = "push-diagnostics.regular-push"
            static let regularDecrypt = "push-diagnostics.regular-decrypt"
            static let voIPPush = "push-diagnostics.voip-push"
            static let voIPDecrypt = "push-diagnostics.voip-decrypt"
            static let voIPCallKit = "push-diagnostics.voip-callkit"
            static let voIPJMI = "push-diagnostics.voip-jmi"
            static let wake = "push-diagnostics.wake"
        }

        static func clearRegistration(_ channel: AppPushDiagnosticsChannel) {
            defaults?.removeObject(forKey: registrationKey(channel))
        }

        static func recordRegistration(
            _ channel: AppPushDiagnosticsChannel,
            account: String,
            success: Bool,
            error: String? = nil
        ) {
            var value = success ? "success" : "failed"
            value += " account=\(account)"
            if let error {
                value += " error=\(error)"
            }
            set(value, forKey: registrationKey(channel))
        }

        static func recordRegularPushReceived() {
            set("received", forKey: Key.regularPush)
        }

        static func recordRegularDecrypt(_ value: String) {
            set(value, forKey: Key.regularDecrypt)
        }

        static func recordVoIPPushReceived() {
            set("received", forKey: Key.voIPPush)
        }

        static func recordVoIPDecrypt(_ value: String) {
            set(value, forKey: Key.voIPDecrypt)
        }

        static func recordVoIPCallKit(_ value: String) {
            set(value, forKey: Key.voIPCallKit)
        }

        static func recordVoIPJMI(_ value: String) {
            set(value, forKey: Key.voIPJMI)
        }

        static func recordWake(_ value: String) {
            set(value, forKey: Key.wake)
        }

        static func snapshot() -> AppPushDiagnosticsStoredSnapshot {
            AppPushDiagnosticsStoredSnapshot(
                regularRegistration: value(Key.regularRegistration),
                voIPRegistration: value(Key.voIPRegistration),
                regularPush: value(Key.regularPush),
                regularDecrypt: value(Key.regularDecrypt),
                voIPPush: value(Key.voIPPush),
                voIPDecrypt: value(Key.voIPDecrypt),
                voIPCallKit: value(Key.voIPCallKit),
                voIPJMI: value(Key.voIPJMI),
                wake: value(Key.wake)
            )
        }

        private static var defaults: UserDefaults? {
            guard let identifier = AppSharedConfiguration.appGroupIdentifier else { return nil }
            return UserDefaults(suiteName: identifier)
        }

        private static func registrationKey(_ channel: AppPushDiagnosticsChannel) -> String {
            switch channel {
            case .regular:
                Key.regularRegistration

            case .voIP:
                Key.voIPRegistration
            }
        }

        private static func set(_ value: String, forKey key: String) {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            defaults?.set("\(formatter.string(from: Date())) \(value)", forKey: key)
        }

        private static func value(_ key: String) -> String {
            defaults?.string(forKey: key) ?? "never"
        }
    }
#endif
