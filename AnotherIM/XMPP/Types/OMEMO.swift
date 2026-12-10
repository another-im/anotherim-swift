import Foundation

/// The three verdicts a person can give a device's key: the `state` of
/// `omemo trust` (porting guide §F1). `compromised` is the backend's alone.
enum OMEMOTrustChoice: String, CaseIterable, Equatable, Hashable, Identifiable, Sendable {
    case trusted
    case undecided
    case untrusted

    var id: String {
        rawValue
    }

    /// What the picker's segment says (`TrustPicker.qml`: Trust / Undecided / Don't trust).
    var title: String {
        switch self {
        case .trusted: return String(localized: "Omemo.trust.choice.trusted", defaultValue: "Trust")
        case .undecided: return String(localized: "Omemo.trust.choice.undecided", defaultValue: "Undecided")
        case .untrusted: return String(localized: "Omemo.trust.choice.untrusted", defaultValue: "Don't trust")
        }
    }
}

/// What the backend makes of a device's key, from the `trust` of an
/// `omemo_trust` row.
enum OMEMOTrustState: Equatable, Hashable, Sendable {
    case trusted
    case untrusted
    case undecided
    /// The identity key changed under us; `newFingerprint` is the key the
    /// device claims now. The state is sticky (omemo.tcl: nothing clears it
    /// but `accept_identity`), so no picker is offered.
    case compromised(newFingerprint: String)

    init(wire: String, newFingerprint: String) {
        switch wire {
        case "trusted", "blind": self = .trusted
        case "untrusted": self = .untrusted
        case "compromised": self = .compromised(newFingerprint: newFingerprint)
        default: self = .undecided
        }
    }

    /// The choice the state answers to; `nil` for a compromised device.
    var choice: OMEMOTrustChoice? {
        switch self {
        case .trusted: return .trusted
        case .untrusted: return .untrusted
        case .undecided: return .undecided
        case .compromised: return nil
        }
    }

    /// Whether a person can change it from here (`OmemoDevicesModel::Device::settable`).
    var isSettable: Bool {
        if case .compromised = self { return false }
        return true
    }

    var isCompromised: Bool {
        !isSettable
    }

    var title: String {
        switch self {
        case .trusted: return String(localized: .omemoSecurityTrustTrusted)
        case .untrusted: return String(localized: .omemoSecurityTrustDistrusted)
        case .undecided: return String(localized: .omemoSecurityTrustUnknown)
        case .compromised: return String(localized: "Omemo.trust.compromised", defaultValue: "Compromised – key changed")
        }
    }
}

/// An OMEMO fingerprint as people compare them: 8-hex-character groups.
enum OMEMOFingerprint {
    /// The hex without whitespace, upper-cased.
    static func normalized(_ hex: String) -> String {
        hex.filter { !$0.isWhitespace }.uppercased()
    }

    /// `fingerprintGroups` of the JS client: the key in groups of eight.
    static func groups(_ hex: String) -> [String] {
        let clean = Array(normalized(hex))
        guard !clean.isEmpty else { return [] }
        return stride(from: 0, to: clean.count, by: 8).map { offset in
            String(clean[offset ..< min(offset + 8, clean.count)])
        }
    }

    /// The groups joined by spaces: what a tap copies.
    static func spaced(_ hex: String) -> String {
        groups(hex).joined(separator: " ")
    }
}

/// One device as the trust list shows it, built from an `OmemoTrustRow`.
struct OMEMODevice: Equatable, Hashable, Identifiable, Sendable {
    /// The OMEMO device id.
    let id: Int
    /// The identity key, hex, as the backend sent it.
    let fingerprint: String
    /// The device's published name (OMEMO 2's label); `""` when it has none.
    let label: String
    /// Whether the device is on the peer's current device list.
    let active: Bool
    let trust: OMEMOTrustState
    /// A trusted key the user checked (`trust` with no `blind`); false for one trusted blindly.
    let verified: Bool
    /// The OMEMO versions it speaks: `v2`, `legacy`.
    let profiles: [String]
    /// When it was last heard from; nil when never.
    let lastActive: Date?

    init(
        id: Int,
        fingerprint: String,
        label: String,
        active: Bool,
        trust: OMEMOTrustState,
        verified: Bool = true,
        profiles: [String] = [],
        lastActive: Date? = nil
    ) {
        self.id = id
        self.fingerprint = fingerprint
        self.label = label
        self.active = active
        self.trust = trust
        self.verified = verified
        self.profiles = profiles
        self.lastActive = lastActive
    }

    /// A refusal made before the key came (`pending`) is shown as the
    /// device's trust: it is what the backend keeps and applies to the key.
    init(_ row: OmemoTrustRow) {
        self.init(
            id: row.device,
            fingerprint: row.fingerprint,
            label: row.label,
            active: row.active,
            trust: OMEMOTrustState(wire: row.pending.isEmpty ? row.trust : row.pending, newFingerprint: row.newFingerprint),
            verified: row.verified && row.trust != "blind",
            profiles: row.profiles,
            lastActive: row.lastActive > 0 ? Date(timeIntervalSince1970: TimeInterval(row.lastActive)) : nil
        )
    }

    /// Whether the device's key is in; until it is, the backend refuses to
    /// trust it ({OMEMO TRUST_NO_KEY}) and lists no fingerprint.
    var hasKey: Bool {
        !fingerprint.isEmpty
    }

    /// What the picker offers: no Trust for a key nobody has seen.
    var choices: [OMEMOTrustChoice] {
        hasKey ? OMEMOTrustChoice.allCases : [.undecided, .untrusted]
    }

    /// The fingerprint in 8-hex groups.
    var fingerprintGroups: [String] {
        OMEMOFingerprint.groups(fingerprint)
    }

    /// The key a compromised device claims now, in 8-hex groups; empty otherwise.
    var newFingerprintGroups: [String] {
        if case .compromised(let newFingerprint) = trust {
            return OMEMOFingerprint.groups(newFingerprint)
        }
        return []
    }

    var isSettable: Bool {
        trust.isSettable
    }

    /// The label, or "Unnamed device" when the device published none.
    var displayName: String {
        label.isEmpty ? String(localized: "Omemo.devices.unnamed", defaultValue: "Unnamed device") : label
    }
}

extension Array where Element == OMEMODevice {
    /// The rows whose trust a person can change.
    var settable: [OMEMODevice] {
        filter(\.isSettable)
    }

    /// The choice every changeable row shares, or `nil` when they differ
    /// (`OmemoDevices.commonTrust`): what "Set all" shows.
    var commonTrust: OMEMOTrustChoice? {
        var shared: OMEMOTrustChoice?
        for device in self where device.isSettable {
            guard let choice = device.trust.choice else { continue }
            if let shared, shared != choice { return nil }
            shared = choice
        }
        return shared
    }

    /// Active devices first, then by id, so a list reads the same each time.
    func sortedForDisplay() -> [OMEMODevice] {
        sorted { lhs, rhs in
            if lhs.active != rhs.active { return lhs.active }
            return lhs.id < rhs.id
        }
    }
}

// MARK: - The chat's security line

/// What the line under a chat's header says (the FFI app's dialog states,
/// rebuilt from `omemo is_enabled` and `omemo trust_list`): hidden once the
/// chat is encrypted to devices that need nothing from the reader.
enum ChatSecurityState: Equatable, Sendable {
    /// `omemo is_enabled` has not answered.
    case loading
    /// The chat sends plaintext.
    case disabled
    /// Encryption is on and the peer announced no device, so nothing can be sent encrypted.
    case noDevices
    /// A device waits for a decision, or its key changed.
    case review
    case encrypted

    init(enabled: Bool?, devices: [OmemoTrustRow]?) {
        guard let enabled else {
            self = .loading
            return
        }
        guard enabled else {
            self = .disabled
            return
        }
        guard let devices else {
            // The list comes right after the switch; until it does, nothing
            // says a message would reach anyone encrypted.
            self = .loading
            return
        }
        let active = devices.filter(\.active)
        if active.isEmpty {
            self = .noDevices
        } else if active.contains(where: { ($0.pending.isEmpty && $0.trust == "undecided") || $0.trust == "compromised" || !$0.newFingerprint.isEmpty }) {
            self = .review
        } else if !active.contains(where: { OMEMOTrustState(wire: $0.trust, newFingerprint: "") == .trusted }) {
            // Every device distrusted: nothing is encrypted to anyone until
            // one is trusted, which the keys are where to do.
            self = .review
        } else {
            self = .encrypted
        }
    }

    /// The line is drawn for everything but an encrypted chat, and not
    /// before the state is known (F2: no flash on open).
    var isShown: Bool {
        self != .encrypted && self != .loading
    }
}
