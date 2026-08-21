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
        case .none: return L10n.Omemo.Security.Proto.none
        case .omemo1: return L10n.Omemo.Security.Proto.omemo1
        case .omemo2: return L10n.Omemo.Security.Proto.omemo2
        }
    }
}

enum OMEMOPolicy: CaseIterable, Equatable, Hashable, Identifiable {
    case plaintext
    case preferEncrypted
    case requireEncrypted

    var id: Self {
        self
    }

    init(_ value: axc_omemo_public_policy_t) {
        switch value {
        case AXC_OMEMO_POLICY_PUBLIC_PLAINTEXT: self = .plaintext
        case AXC_OMEMO_POLICY_PUBLIC_BLOCKED: self = .requireEncrypted
        default: self = .preferEncrypted
        }
    }

    var title: String {
        switch self {
        case .plaintext: return L10n.Omemo.Policy.plainText
        case .preferEncrypted: return L10n.Omemo.Policy.preferEncrypted
        case .requireEncrypted: return L10n.Omemo.Policy.requireEncrypted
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
    case requiredUnavailable
    case failed

    var title: String {
        switch self {
        case .disabled: return L10n.Omemo.Security.Status.disabled
        case .discoveringDevices: return L10n.Omemo.Security.Status.discoveringDevices
        case .fetchingBundles: return L10n.Omemo.Security.Status.fetchingBundles
        case .readyOMEMO1, .readyOMEMO2: return L10n.Omemo.Security.Status.ready
        case .noDevices: return L10n.Omemo.Security.Status.noDevices
        case .untrustedIdentity: return L10n.Omemo.Security.Status.trustRequired
        case .requiredUnavailable: return L10n.Omemo.Security.Status.requiredUnavailable
        case .failed: return L10n.Omemo.Security.Status.failed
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
        case .unknown: return L10n.Omemo.Security.Trust.unknown
        case .trusted: return L10n.Omemo.Security.Trust.trusted
        case .distrusted: return L10n.Omemo.Security.Trust.distrusted
        case .blindTrusted: return L10n.Omemo.Security.Trust.blindTrusted
        case .selfTofu: return L10n.Omemo.Security.Trust.selfTofu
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
    let effectiveProtocol: OMEMOProtocol
    let effectivePolicy: OMEMOPolicy
    let lastError: String?

    var permitsSending: Bool {
        switch status {
        case .discoveringDevices, .fetchingBundles, .readyOMEMO1, .readyOMEMO2:
            return true

        case .disabled:
            return effectivePolicy == .plaintext

        case .noDevices, .untrustedIdentity, .requiredUnavailable, .failed:
            return false
        }
    }

    var needsSynchronization: Bool {
        switch status {
        case .discoveringDevices, .fetchingBundles:
            return true

        default:
            return false
        }
    }
}

struct OMEMOSync: Equatable {
    let operationID: XMPPOperationID
    let jid: BareJID
    let status: OMEMODialogStatus
    let revision: UInt64
}

struct OMEMODialogPolicyOverride: Equatable {
    let hasOverride: Bool
    let policy: OMEMOPolicy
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
    var permitsPlaintextRetry: Bool {
        direction == .outbound
            && delivery == .failed
            && encryption == .none
    }

    func permitsOMEMOPlaintextFallback(effectivePolicy: OMEMOPolicy?) -> Bool {
        guard direction == .outbound else { return false }
        guard delivery == .pending else { return false }
        guard effectivePolicy == .preferEncrypted else { return false }
        guard body?.isEmpty == false else { return false }
        return encryption == .omemo1 || encryption == .omemo2
    }
}
