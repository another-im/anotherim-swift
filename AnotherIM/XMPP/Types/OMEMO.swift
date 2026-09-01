import AnotherXMPPC
import Foundation

enum OMEMOProtocol: Equatable, Hashable {
    case none
    case omemo1
    case omemo2

    init(_ value: axc_omemo_public_profile_t) {
        switch value {
        case AXC_OMEMO_PUBLIC_PROFILE_LEGACY: self = .omemo1
        case AXC_OMEMO_PUBLIC_PROFILE_V2: self = .omemo2
        default: self = .none
        }
    }

    var cValue: axc_omemo_public_profile_t {
        switch self {
        case .none: return AXC_OMEMO_PUBLIC_PROFILE_NONE
        case .omemo1: return AXC_OMEMO_PUBLIC_PROFILE_LEGACY
        case .omemo2: return AXC_OMEMO_PUBLIC_PROFILE_V2
        }
    }

    var title: String {
        switch self {
        case .none: return String(localized: .omemoSecurityProtoNone)
        case .omemo1: return String(localized: .omemoSecurityProtoOmemo1)
        case .omemo2: return String(localized: .omemoSecurityProtoOmemo2)
        }
    }
}

enum OMEMOPolicy: Equatable, Hashable {
    case encrypted
    case blocked
    case plaintext

    init(_ value: axc_omemo_public_policy_t) {
        switch value {
        case AXC_OMEMO_POLICY_PUBLIC_BLOCKED: self = .blocked
        case AXC_OMEMO_POLICY_PUBLIC_PLAINTEXT: self = .plaintext
        default: self = .encrypted
        }
    }

    var title: String {
        switch self {
        case .encrypted: return String(localized: .omemoPolicyEncrypted)
        case .blocked: return String(localized: .omemoPolicyBlocked)
        case .plaintext: return String(localized: .omemoPolicyPlainText)
        }
    }
}

enum OMEMODialogStatus: Equatable {
    case disabled
    case discoveringDevices
    case fetchingBundles
    case readyOMEMO1
    case readyOMEMO2
    case noDevices
    case untrustedIdentity
    case blocked
    case failed

    var title: String {
        switch self {
        case .disabled: return String(localized: .omemoSecurityStatusDisabled)
        case .discoveringDevices: return String(localized: .omemoSecurityStatusDiscoveringDevices)
        case .fetchingBundles: return String(localized: .omemoSecurityStatusFetchingBundles)
        case .readyOMEMO1, .readyOMEMO2: return String(localized: .omemoSecurityStatusReady)
        case .noDevices: return String(localized: .omemoSecurityStatusNoDevices)
        case .untrustedIdentity: return String(localized: .omemoSecurityStatusTrustRequired)
        case .blocked: return String(localized: .omemoSecurityStatusBlocked)
        case .failed: return String(localized: .omemoSecurityStatusFailed)
        }
    }
}

enum OMEMOTrust: CaseIterable, Equatable, Hashable, Identifiable {
    case unknown
    case trusted
    case distrusted
    case blindTrusted
    case selfTofu

    var id: Self {
        self
    }

    init(_ value: axc_omemo_trust_t) {
        switch value {
        case AXC_OMEMO_TRUST_TRUSTED: self = .trusted
        case AXC_OMEMO_TRUST_DISTRUSTED: self = .distrusted
        case AXC_OMEMO_TRUST_BLIND_TRUSTED: self = .blindTrusted
        case AXC_OMEMO_TRUST_SELF_TOFU: self = .selfTofu
        default: self = .unknown
        }
    }

    var cValue: axc_omemo_trust_t {
        switch self {
        case .unknown:
            return AXC_OMEMO_TRUST_UNKNOWN

        case .trusted:
            return AXC_OMEMO_TRUST_TRUSTED

        case .distrusted:
            return AXC_OMEMO_TRUST_DISTRUSTED

        case .blindTrusted:
            return AXC_OMEMO_TRUST_BLIND_TRUSTED

        case .selfTofu:
            return AXC_OMEMO_TRUST_SELF_TOFU
        }
    }

    var isUserSettable: Bool {
        self == .trusted || self == .distrusted
    }

    var title: String {
        switch self {
        case .unknown: return String(localized: .omemoSecurityTrustUnknown)
        case .trusted: return String(localized: .omemoSecurityTrustTrusted)
        case .distrusted: return String(localized: .omemoSecurityTrustDistrusted)
        case .blindTrusted: return String(localized: .omemoSecurityTrustBlindTrusted)
        case .selfTofu: return String(localized: .omemoSecurityTrustSelfTofu)
        }
    }
}

enum OMEMOIdentityChangeType: Equatable {
    case observed
    case changed
    case trustChanged
}

struct OMEMOIdentityID: Hashable {
    let jid: BareJID
    let `protocol`: OMEMOProtocol
    let deviceID: UInt32
}

struct OMEMOIdentitySnapshot: Equatable, Identifiable {
    let jid: BareJID
    let `protocol`: OMEMOProtocol
    let deviceID: UInt32
    let trust: OMEMOTrust
    let currentDevice: Bool
    let fingerprint: String

    var id: OMEMOIdentityID {
        OMEMOIdentityID(jid: jid, protocol: `protocol`, deviceID: deviceID)
    }
}

struct OMEMODeviceGroupID: Hashable {
    let jid: BareJID
    let deviceID: UInt32
}

struct OMEMODeviceGroup: Identifiable {
    let jid: BareJID
    let deviceID: UInt32
    let identities: [OMEMOIdentitySnapshot]

    var id: OMEMODeviceGroupID {
        OMEMODeviceGroupID(jid: jid, deviceID: deviceID)
    }

    var currentDevice: Bool {
        identities.contains(where: \.currentDevice)
    }
}

extension Array where Element == OMEMOIdentitySnapshot {
    func groupedByDevice() -> [OMEMODeviceGroup] {
        Dictionary(grouping: self) { identity in
            OMEMODeviceGroupID(jid: identity.jid, deviceID: identity.deviceID)
        }
        .map { identifier, identities in
            OMEMODeviceGroup(
                jid: identifier.jid,
                deviceID: identifier.deviceID,
                identities: identities.sorted {
                    $0.protocol.sortOrder > $1.protocol.sortOrder
                }
            )
        }
        .sorted { lhs, rhs in
            if lhs.currentDevice != rhs.currentDevice {
                return lhs.currentDevice
            }
            return lhs.deviceID < rhs.deviceID
        }
    }
}

struct OMEMOIdentityChange: Equatable {
    let type: OMEMOIdentityChangeType
    let identity: OMEMOIdentitySnapshot
}

struct OMEMODialogSnapshot: Equatable {
    let jid: BareJID
    let revision: UInt64
    let status: OMEMODialogStatus
    let trustedCount: Int
    let unknownCount: Int
    let distrustedCount: Int
    let missingBundleCount: Int
    let blockingOwnDeviceCount: Int
    let blockingPeerDeviceCount: Int
    let trustBlockingOwnDeviceCount: Int
    let trustBlockingPeerDeviceCount: Int
    let pendingOwnDeviceCount: Int
    let pendingPeerDeviceCount: Int
    let readinessActive: Bool
    let effectiveProtocol: OMEMOProtocol
    let effectivePolicy: OMEMOPolicy
    let policyReason: String?

    var permitsSending: Bool {
        switch status {
        case .discoveringDevices, .fetchingBundles, .readyOMEMO1, .readyOMEMO2:
            return true

        case .disabled:
            return effectivePolicy == .plaintext

        case .noDevices, .untrustedIdentity, .blocked, .failed:
            return false
        }
    }

    var needsSynchronization: Bool {
        status == .discoveringDevices
    }
}

struct OMEMOSync: Equatable {
    let operationID: XMPPOperationID
    let jid: BareJID
    let status: OMEMODialogStatus
    let revision: UInt64
}

extension OMEMOProtocol {
    var sortOrder: Int {
        switch self {
        case .none:
            return 0

        case .omemo1:
            return 1

        case .omemo2:
            return 2
        }
    }
}

extension MessageSnapshot {
    var permitsRetry: Bool {
        direction == .outbound && delivery == .failed
    }

    func permitsOMEMOPlaintextFallback(effectivePolicy: OMEMOPolicy?) -> Bool {
        guard direction == .outbound else { return false }
        guard delivery == .pending else { return false }
        guard let effectivePolicy, effectivePolicy != .blocked else { return false }
        guard body?.isEmpty == false else { return false }
        return encryption == .omemo1 || encryption == .omemo2
    }
}
