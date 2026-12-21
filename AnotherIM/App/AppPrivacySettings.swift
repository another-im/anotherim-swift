import Foundation

struct AppPrivacySettings: Equatable {
    /// The switches libtacky's setting table holds (`PrivacySwitch`), read
    /// from the backend rather than kept here: they travel with the profile
    /// and its backups, and a value never written keeps libtacky's default
    /// unwritten. What each holds until the backend answers is that default.
    var backend: [PrivacySwitch: Bool] = PrivacySwitch.defaults
    /// `link_previews` as libtacky reads it, unset `sender`
    var linkPreviews = LinkPreviewChoice.sender
    /// each account's choices as `setting privacy_status` last said them
    var accounts: [BareJID: TackyTypes.PrivacyStatus] = [:]
    /// this device's OMEMO id on each account, to tell it from the account's other devices
    var ownDevices: [BareJID: Int] = [:]
    /// accounts with a choice written while they were not connected (`PrivacyChoice.unsyncedKey`)
    var unsynced: Set<BareJID> = []

    func isOn(_ setting: PrivacySwitch) -> Bool {
        backend[setting] ?? setting.defaultOn
    }

    /// a link we send gets a preview, which this device fetches
    var linkPreviewsSent: Bool {
        linkPreviews == .always
    }

    /// an account not read yet takes the private value, as the web does
    func isOn(_ choice: PrivacyChoice, account: BareJID) -> Bool {
        (accounts[account]?.values ?? PrivacyChoice.privateValues)[keyPath: choice.value]
    }

    /// this device keeps its own values for the account (`privacy_local`)
    func isLocal(_ account: BareJID) -> Bool {
        accounts[account]?.local ?? false
    }

    /// how many of the account's other devices keep their own values; none while this device's id is unknown
    func othersLocal(_ account: BareJID) -> Int {
        guard let own = ownDevices[account] else { return 0 }
        return (accounts[account]?.devices ?? []).filter { $0.local && $0.dev != own }.count
    }

    /// a choice written here waits for the account to connect, and this device's choices are the account's
    func isUnsynced(_ account: BareJID) -> Bool {
        unsynced.contains(account) && !isLocal(account)
    }

    /// whether a stranger may ring, by account, for the call tier
    var callsFromStrangers: [String: Bool] {
        Dictionary(uniqueKeysWithValues: accounts.map { ($0.key.rawValue, $0.value.values.callsFromStrangers) })
    }

    /// The switches from a `setting get_many` answer.
    mutating func read(_ values: [String: String]) {
        backend = PrivacySwitch.read(values)
        linkPreviews = LinkPreviewChoice(stored: values[PrivacySwitch.linkPreviews.key] ?? "")
    }

    /// A switch as just written (`PrivacySwitch.stored(on:)`).
    mutating func set(_ setting: PrivacySwitch, on: Bool) {
        backend[setting] = on
        if setting == .linkPreviews {
            linkPreviews = on ? .always : .never
        }
    }

    /// `link_previews` as just written
    mutating func set(_ choice: LinkPreviewChoice) {
        linkPreviews = choice
        backend[.linkPreviews] = choice != .never
    }

    /// shown at once; one never read stays private until its read back
    mutating func set(_ choice: PrivacyChoice, on: Bool, account: BareJID) {
        accounts[account]?.values[keyPath: choice.value] = on
    }

    mutating func setLocal(_ on: Bool, account: BareJID) {
        accounts[account]?.local = on
    }
}

/// The privacy choices that are each account's since libtacky 1.4.0
/// (libtacky#88), carried to the account's verified devices: read from
/// `setting privacy_status`, whose values libtacky's gates use, and written
/// with `-acc`, as anotherim-js state/privacy-choices.ts does.
enum PrivacyChoice: String, CaseIterable, Sendable {
    /// XEP-0184 receipts and XEP-0333 read markers.
    case sendChatMarkers = "send_chat_markers"
    /// Our XEP-0333 read markers to every room, not private rooms alone;
    /// `send_chat_markers` off still sends none anywhere.
    case roomMarkersPublic = "room_markers_public"
    /// XEP-0085 chat states.
    case sendChatStates = "send_chat_states"
    /// XEP-0319 idle time in our presence (`IdleReport`).
    case shareLastActive = "send_idle"
    /// A stranger's 1:1 message is kept.
    case messagesFromStrangers = "messages_from_strangers"
    /// A stranger's call propose alone; unset follows the messages.
    case callsFromStrangers = "calls_from_strangers"
    /// The chat gate's switch (ChatPresenceGate.swift).
    case contactsFirst = "contacts_first"

    /// the account setting that keeps this device's own values, never synced
    static let localKey = "privacy_local"
    /// the app's own account setting: "1" from a choice written while the account was not connected until it next
    /// connects, when libtacky sends what waits (sync.tcl `Flush` at `<Ready>`); libtacky says nothing of the
    /// sending itself, so this never means "sent"
    static let unsyncedKey = "privacy_unsynced"

    var key: String {
        rawValue
    }

    var value: WritableKeyPath<TackyTypes.PrivacyValues, Bool> {
        switch self {
        case .sendChatMarkers: \.sendChatMarkers
        case .roomMarkersPublic: \.roomMarkersPublic
        case .sendChatStates: \.sendChatStates
        case .shareLastActive: \.sendIdle
        case .messagesFromStrangers: \.messagesFromStrangers
        case .callsFromStrangers: \.callsFromStrangers
        case .contactsFirst: \.contactsFirst
        }
    }

    /// what the app decides by before an account is read (sync-0.md §7.6)
    static let privateValues = TackyTypes.PrivacyValues(
        callsFromStrangers: false,
        contactsFirst: true,
        messagesFromStrangers: false,
        roomMarkersPublic: false,
        sendChatMarkers: false,
        sendChatStates: false,
        sendIdle: false
    )

    /// a `setting Changed` that may change an account's values
    static func changes(_ key: String) -> Bool {
        key == localKey || PrivacyChoice(rawValue: key) != nil
    }
}

/// The installation's privacy switches anotherim-js keeps in libtacky's
/// `setting` table (views/preferences.ts, `#privacy`; keys from
/// state/preferences.ts), with the same keys and words so a profile read by
/// either client means the same. Each reads `""` (never written) as its
/// default, as the web's `settings.get(key, dflt)` does.
enum PrivacySwitch: String, CaseIterable, Sendable {
    /// XEP-0511 (state/preferences.ts `linkPreviewsOn`): on unless `never`;
    /// libtacky's own default `sender` reads as on.
    case linkPreviews = "link_previews"
    /// XEP-0385 metadata beside OMEMO 0.3 ciphertext: off unless `1`, as libtacky reads it.
    case legacyFileMetadata = "legacy_file_metadata"
    /// The master switch of kept history: on unless `0`; off purges.
    case preserveHistory = "preserve_history"
    /// Calls and direct files through the server's TURN relay only, so no
    /// peer learns this device's address (state/relay-only.ts, libtacky
    /// 1.2.13): off unless `1`.
    case relayOnly = "ice_relay_only"
    /// Other people's pictures (libtacky 1.4.0; state/preferences.ts `PROFILE_STYLES`): on unless `0`. off, libtacky
    /// asks for none, keeps none and drops those kept; our own stay.
    case profileStyles = "profile_styles"

    var key: String {
        rawValue
    }

    /// What a key never written means.
    var defaultOn: Bool {
        switch self {
        case .relayOnly, .legacyFileMetadata:
            false

        case .linkPreviews, .preserveHistory, .profileStyles:
            true
        }
    }

    static var defaults: [PrivacySwitch: Bool] {
        Dictionary(uniqueKeysWithValues: allCases.map { ($0, $0.defaultOn) })
    }

    /// The stored word as the switch reads it.
    func isOn(stored value: String) -> Bool {
        switch self {
        case .linkPreviews:
            value != "never"

        case .preserveHistory, .profileStyles:
            value != "0"

        case .relayOnly, .legacyFileMetadata:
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
    /// from it keeps its default.
    static func read(_ values: [String: String]) -> [PrivacySwitch: Bool] {
        Dictionary(uniqueKeysWithValues: allCases.map { ($0, $0.isOn(stored: values[$0.key] ?? "")) })
    }
}

/// XEP-0511 link previews (libtacky's `link_previews`): none, those others attach shown, or ours made too, which
/// this device fetches; any other word, and unset, is `sender`, as libtacky reads it
enum LinkPreviewChoice: String, CaseIterable, Identifiable, Sendable {
    case never
    case sender
    case always

    init(stored value: String) {
        self = Self(rawValue: value) ?? .sender
    }

    var id: Self {
        self
    }

    var title: String {
        switch self {
        case .never: String(localized: "Privacy.linkPreviews.never", defaultValue: "Off")
        case .sender: String(localized: "Privacy.linkPreviews.sender", defaultValue: "From others")
        case .always: String(localized: "Privacy.linkPreviews.always", defaultValue: "All")
        }
    }
}

/// one account's `privacy_status` and, when asked, this device's OMEMO id there
struct PrivacyAnswer: Sendable {
    let account: BareJID
    let status: TackyTypes.PrivacyStatus?
    let device: Int?
    var unsynced = false
}
