import Foundation

struct AppPrivacySettings: Equatable {
    var deliveryReceipts: Bool
    var typingStatus: Bool
    /// The switches libtacky's setting table holds (`PrivacySwitch`), read
    /// from the backend rather than kept here: they travel with the profile
    /// and its backups, and a value never written keeps libtacky's default
    /// unwritten. What each holds until the backend answers is that default.
    var backend: [PrivacySwitch: Bool] = PrivacySwitch.defaults
    /// Whether a link we send gets a preview, which this device fetches:
    /// `link_previews` is `always`. libtacky's default `sender` shows what a
    /// sender attached and fetches nothing, though the switch reads on.
    var linkPreviewsSent = false
    /// Whether `calls_from_strangers` has a word of its own; unset, it
    /// follows `messages_from_strangers`, as libtacky reads it.
    var callsFromStrangersWritten = false

    /// The switch as last read or written; its default before either.
    func isOn(_ setting: PrivacySwitch) -> Bool {
        backend[setting] ?? setting.defaultOn
    }

    /// The switches from a `setting get_many` answer.
    mutating func read(_ values: [String: String]) {
        backend = PrivacySwitch.read(values)
        linkPreviewsSent = values[PrivacySwitch.linkPreviews.key] == PrivacySwitch.linkPreviews.stored(on: true)
        callsFromStrangersWritten = !(values[PrivacySwitch.callsFromStrangers.key] ?? "").isEmpty
    }

    /// A switch as just written (`PrivacySwitch.stored(on:)`).
    mutating func set(_ setting: PrivacySwitch, on: Bool) {
        backend[setting] = on
        switch setting {
        case .linkPreviews:
            linkPreviewsSent = on

        case .callsFromStrangers:
            callsFromStrangersWritten = true

        case .messagesFromStrangers where !callsFromStrangersWritten:
            backend[.callsFromStrangers] = on

        default:
            break
        }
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
            )
        )
    }

    func save(to defaults: UserDefaults = .standard) {
        defaults.set(deliveryReceipts, forKey: Keys.deliveryReceipts)
        defaults.set(typingStatus, forKey: Keys.typingStatus)
    }
}

private extension AppPrivacySettings {
    enum Keys {
        static let deliveryReceipts = "deliveryReceipts"
        static let typingStatus = "typingStatus"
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
    /// A stranger's 1:1 message (state/preferences.ts): dropped unless `1`.
    case messagesFromStrangers = "messages_from_strangers"
    /// A stranger's call propose alone (libtacky 1.2.0): unset follows
    /// `messages_from_strangers` (`read`).
    case callsFromStrangers = "calls_from_strangers"
    /// Calls and direct files through the server's TURN relay only, so no
    /// peer learns this device's address (state/relay-only.ts, libtacky
    /// 1.2.13): off unless `1`.
    case relayOnly = "ice_relay_only"
    /// Our XEP-0333 read markers to every room, not private rooms alone
    /// (libtacky 1.2.22): off unless `1`; `send_chat_markers` `0` still
    /// sends none anywhere.
    case roomMarkersPublic = "room_markers_public"

    var key: String {
        rawValue
    }

    /// What a key never written means.
    var defaultOn: Bool {
        switch self {
        case .contactsFirst, .messagesFromStrangers, .callsFromStrangers, .relayOnly, .roomMarkersPublic:
            false

        case .shareLastActive, .linkPreviews, .legacyFileMetadata, .preserveHistory:
            true
        }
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

        case .messagesFromStrangers, .callsFromStrangers, .relayOnly, .roomMarkersPublic:
            value == "1"
        }
    }

    /// The word written for the switch turned on or off. Link previews is
    /// one switch over libtacky's three words, as the web made it (the
    /// user, 2026-11-03): on is `always`, a link we send gets one too.
    func stored(on: Bool) -> String {
        switch self {
        case .linkPreviews:
            on ? "always" : "never"

        default:
            on ? "1" : "0"
        }
    }

    /// Every switch read from a `setting get_many` answer; a key missing
    /// from it keeps its default, `calls_from_strangers` the messages' word.
    static func read(_ values: [String: String]) -> [PrivacySwitch: Bool] {
        Dictionary(uniqueKeysWithValues: allCases.map { setting in
            var stored = values[setting.key] ?? ""
            if setting == .callsFromStrangers, stored.isEmpty {
                stored = values[messagesFromStrangers.key] ?? ""
            }
            return (setting, setting.isOn(stored: stored))
        })
    }
}
