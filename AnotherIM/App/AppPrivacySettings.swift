import Foundation

struct AppPrivacySettings: Equatable {
    var deliveryReceipts: Bool
    var typingStatus: Bool
    var callsFromUnknown: Bool
    var messagesFromUnknown: Bool
    /// The switches libtacky's setting table holds (`PrivacySwitch`), read
    /// from the backend rather than kept here: they travel with the profile
    /// and its backups, and a value never written keeps libtacky's default
    /// unwritten. What each holds until the backend answers is that default.
    var backend: [PrivacySwitch: Bool] = PrivacySwitch.defaults
    /// Whether a link we send gets a preview, which this device fetches:
    /// `link_previews` is `always`. libtacky's default `sender` shows what a
    /// sender attached and fetches nothing, though the switch reads on.
    var linkPreviewsSent = false

    /// The switch as last read or written; its default before either.
    func isOn(_ setting: PrivacySwitch) -> Bool {
        backend[setting] ?? setting.defaultOn
    }

    /// The switches from a `setting get_many` answer.
    mutating func read(_ values: [String: String]) {
        backend = PrivacySwitch.read(values)
        linkPreviewsSent = values[PrivacySwitch.linkPreviews.key] == PrivacySwitch.linkPreviews.stored(on: true)
    }

    /// A switch as just written (`PrivacySwitch.stored(on:)`).
    mutating func set(_ setting: PrivacySwitch, on: Bool) {
        backend[setting] = on
        if setting == .linkPreviews { linkPreviewsSent = on }
    }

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
            )
        )
    }

    func save(to defaults: UserDefaults = .standard) {
        defaults.set(deliveryReceipts, forKey: Keys.deliveryReceipts)
        defaults.set(typingStatus, forKey: Keys.typingStatus)
        defaults.set(callsFromUnknown, forKey: Keys.callsFromUnknown)
        defaults.set(messagesFromUnknown, forKey: Keys.messagesFromUnknown)
    }
}

private extension AppPrivacySettings {
    enum Keys {
        static let deliveryReceipts = "deliveryReceipts"
        static let typingStatus = "typingStatus"
        static let callsFromUnknown = "callsFromUnknown"
        static let messagesFromUnknown = "messagesFromUnknown"
    }
}

/// The privacy switches anotherim-js keeps in libtacky's `setting` table
/// (views/preferences.ts, `#privacy`; keys from state/presence-gate.ts,
/// state/idle.ts and state/preferences.ts), with the same keys and words so
/// a profile read by either client means the same. Each reads `""` (never
/// written) as its default, as the web's `settings.get(key, dflt)` does.
enum PrivacySwitch: String, CaseIterable, Sendable {
    /// The chat gate's switch (state/presence-gate.ts): off unless set.
    case contactsFirst = "contacts_first"
    /// XEP-0319 idle time in our presence (state/idle.ts): on unless `0`.
    case shareLastActive = "send_idle"
    /// XEP-0511 (state/preferences.ts `linkPreviewsOn`): on unless `never`;
    /// libtacky's own default `sender` reads as on.
    case linkPreviews = "link_previews"
    /// XEP-0385 metadata beside OMEMO 0.3 ciphertext: on unless `0`.
    case legacyFileMetadata = "legacy_file_metadata"
    /// The master switch of kept history: on unless `0`; off purges.
    case preserveHistory = "preserve_history"

    var key: String {
        rawValue
    }

    /// What a key never written means.
    var defaultOn: Bool {
        self != .contactsFirst
    }

    static var defaults: [PrivacySwitch: Bool] {
        Dictionary(uniqueKeysWithValues: allCases.map { ($0, $0.defaultOn) })
    }

    /// The stored word as the switch reads it.
    func isOn(stored value: String) -> Bool {
        switch self {
        case .contactsFirst:
            !value.isEmpty && value != "0"

        case .linkPreviews:
            value != "never"

        case .shareLastActive, .legacyFileMetadata, .preserveHistory:
            value != "0"
        }
    }

    /// The word written for the switch turned on or off. Link previews is
    /// one switch over libtacky's three words, as the web made it (the
    /// user, 2026-11-03): on is `always`, a link we send gets one too.
    func stored(on: Bool) -> String {
        switch self {
        case .linkPreviews:
            on ? "always" : "never"

        case .contactsFirst, .shareLastActive, .legacyFileMetadata, .preserveHistory:
            on ? "1" : "0"
        }
    }

    /// Every switch read from a `setting get_many` answer; a key missing
    /// from it keeps its default.
    static func read(_ values: [String: String]) -> [PrivacySwitch: Bool] {
        Dictionary(uniqueKeysWithValues: allCases.map { setting in
            (setting, setting.isOn(stored: values[setting.key] ?? ""))
        })
    }
}
