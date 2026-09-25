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
    /// but `acceptIdentity`), so no picker is offered.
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

    init(id: Int, fingerprint: String, label: String, active: Bool, trust: OMEMOTrustState) {
        self.id = id
        self.fingerprint = fingerprint
        self.label = label
        self.active = active
        self.trust = trust
    }

    init(_ row: OmemoTrustRow) {
        self.init(
            id: row.device,
            fingerprint: row.fingerprint,
            label: row.label,
            active: row.active,
            trust: OMEMOTrustState(wire: row.trust, newFingerprint: row.newFingerprint)
        )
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
