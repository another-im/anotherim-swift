import AnotherXMPPC
import Foundation

enum OMEMOProtocol: Equatable, Sendable {
    case none
    case omemo1
    case omemo2

    init(_ value: axc_omemo_protocol_t) {
        if value == AXC_OMEMO_PROTOCOL_OMEMO1 {
            self = .omemo1
        } else if value == AXC_OMEMO_PROTOCOL_OMEMO2 {
            self = .omemo2
        } else {
            self = .none
        }
    }

    var cValue: axc_omemo_protocol_t {
        switch self {
        case .none:
            return AXC_OMEMO_PROTOCOL_NONE
        case .omemo1:
            return AXC_OMEMO_PROTOCOL_OMEMO1
        case .omemo2:
            return AXC_OMEMO_PROTOCOL_OMEMO2
        }
    }
}

enum OMEMOPolicy: CaseIterable, Equatable, Identifiable, Sendable {
    case plaintext
    case preferEncrypted
    case requireEncrypted

    var id: Self {
        self
    }

    init(_ value: axc_omemo_policy_t) {
        if value == AXC_OMEMO_POLICY_PLAINTEXT {
            self = .plaintext
        } else if value == AXC_OMEMO_POLICY_REQUIRE_ENCRYPTED {
            self = .requireEncrypted
        } else {
            self = .preferEncrypted
        }
    }

    var cValue: axc_omemo_policy_t {
        switch self {
        case .plaintext:
            return AXC_OMEMO_POLICY_PLAINTEXT
        case .preferEncrypted:
            return AXC_OMEMO_POLICY_PREFER_ENCRYPTED
        case .requireEncrypted:
            return AXC_OMEMO_POLICY_REQUIRE_ENCRYPTED
        }
    }

    var title: String {
        switch self {
        case .plaintext:
            return "Plaintext"
        case .preferEncrypted:
            return "Prefer encrypted"
        case .requireEncrypted:
            return "Require encrypted"
        }
    }
}

enum OMEMODialogStatus: Equatable, Sendable {
    case disabled
    case discoveringDevices
    case fetchingBundles
    case readyOMEMO1
    case readyOMEMO2
    case noDevices
    case untrustedIdentity
    case requiredUnavailable
    case failed

    init(_ value: axc_omemo_dialog_status_t) {
        if value == AXC_OMEMO_DIALOG_DISABLED {
            self = .disabled
        } else if value == AXC_OMEMO_DIALOG_FETCHING_BUNDLES {
            self = .fetchingBundles
        } else if value == AXC_OMEMO_DIALOG_READY_OMEMO1 {
            self = .readyOMEMO1
        } else if value == AXC_OMEMO_DIALOG_READY_OMEMO2 {
            self = .readyOMEMO2
        } else if value == AXC_OMEMO_DIALOG_NO_DEVICES {
            self = .noDevices
        } else if value == AXC_OMEMO_DIALOG_UNTRUSTED_IDENTITY {
            self = .untrustedIdentity
        } else if value == AXC_OMEMO_DIALOG_REQUIRED_UNAVAILABLE {
            self = .requiredUnavailable
        } else if value == AXC_OMEMO_DIALOG_FAILED {
            self = .failed
        } else {
            self = .discoveringDevices
        }
    }
}

enum OMEMOTrust: CaseIterable, Equatable, Identifiable, Sendable {
    case unknown
    case trusted
    case distrusted

    var id: Self {
        self
    }

    init(_ value: axc_omemo_trust_t) {
        if value == AXC_OMEMO_TRUST_TRUSTED {
            self = .trusted
        } else if value == AXC_OMEMO_TRUST_DISTRUSTED {
            self = .distrusted
        } else {
            self = .unknown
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
        }
    }
}

enum OMEMOIdentityChangeType: Equatable, Sendable {
    case observed
    case changed
    case trustChanged

    init(_ value: axc_omemo_identity_change_type_t) {
        if value == AXC_OMEMO_IDENTITY_CHANGED {
            self = .changed
        } else if value == AXC_OMEMO_IDENTITY_TRUST_CHANGED {
            self = .trustChanged
        } else {
            self = .observed
        }
    }
}

struct OMEMOIdentityID: Hashable, Sendable {
    let jid: BareJID
    let `protocol`: OMEMOProtocol
    let deviceID: UInt32
}

struct OMEMOIdentitySnapshot: Equatable, Identifiable, Sendable {
    let jid: BareJID
    let `protocol`: OMEMOProtocol
    let deviceID: UInt32
    let trust: OMEMOTrust
    let fingerprint: String

    var id: OMEMOIdentityID {
        OMEMOIdentityID(jid: jid, protocol: `protocol`, deviceID: deviceID)
    }
}

struct OMEMOIdentityChange: Equatable, Sendable {
    let type: OMEMOIdentityChangeType
    let identity: OMEMOIdentitySnapshot
}

struct OMEMODialogSnapshot: Equatable, Sendable {
    let jid: BareJID
    let revision: UInt64
    let status: OMEMODialogStatus
    let trustedCount: Int
    let unknownCount: Int
    let distrustedCount: Int
    let missingBundleCount: Int
    let effectiveProtocol: OMEMOProtocol
    let effectivePolicy: OMEMOPolicy
    let lastError: String?

    var permitsSending: Bool {
        switch status {
        case .readyOMEMO1, .readyOMEMO2:
            return true
        case .disabled:
            return effectivePolicy == .plaintext
        default:
            return false
        }
    }

    var needsSynchronization: Bool {
        switch status {
        case .readyOMEMO1, .readyOMEMO2, .disabled:
            return false
        default:
            return true
        }
    }
}

struct OMEMOSync: Equatable, Sendable {
    let operationID: XMPPOperationID
    let jid: BareJID
    let status: OMEMODialogStatus
    let revision: UInt64
}

struct OMEMODialogPolicyOverride: Equatable, Sendable {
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
