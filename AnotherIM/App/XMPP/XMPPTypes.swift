import AnotherXMPPC
import Foundation

private func decodeCString(_ buffer: [CChar]) -> String {
    let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
    return String(decoding: bytes, as: UTF8.self)
}

struct BareJID: Comparable, Hashable, Identifiable, Sendable {
    let rawValue: String

    init(_ rawValue: String) throws {
        let candidate = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        var parsed = axc_jid_t()
        let parseResult = candidate.withCString { pointer in
            axc_jid_parse(&parsed, pointer)
        }
        guard parseResult == AXC_OK else {
            throw XMPPError.invalidJID(rawValue)
        }

        let capacity = Int(AXC_JID_LOCALPART_MAX + AXC_JID_DOMAIN_MAX + AXC_JID_RESOURCE_MAX + 3)
        var bareBuffer = [CChar](repeating: 0, count: capacity)
        var fullBuffer = [CChar](repeating: 0, count: capacity)
        let bareResult = axc_jid_format_bare(&parsed, &bareBuffer, bareBuffer.count)
        let fullResult = axc_jid_format_full(&parsed, &fullBuffer, fullBuffer.count)
        guard bareResult == AXC_OK, fullResult == AXC_OK else {
            throw XMPPError.invalidJID(rawValue)
        }

        let bare = decodeCString(bareBuffer)
        let full = decodeCString(fullBuffer)
        guard bare == full else {
            throw XMPPError.invalidJID(rawValue)
        }
        self.rawValue = bare
    }

    var id: String {
        rawValue
    }

    var localpart: String? {
        guard let separator = rawValue.firstIndex(of: "@") else { return nil }
        return String(rawValue[..<separator])
    }

    var domain: String {
        guard let separator = rawValue.firstIndex(of: "@") else { return rawValue }
        return String(rawValue[rawValue.index(after: separator)...])
    }

    static func < (lhs: BareJID, rhs: BareJID) -> Bool {
        lhs.rawValue.localizedCaseInsensitiveCompare(rhs.rawValue) == .orderedAscending
    }
}

struct XMPPClientID: Hashable, Sendable {
    let rawValue: UInt64
}

struct XMPPOperationID: Hashable, Sendable {
    let rawValue: UInt64
}

enum XMPPClientPurpose: Sendable {
    case account(BareJID)
    case login(BareJID)
    case registration(serviceDomain: String)

    var account: BareJID? {
        switch self {
        case .account(let bareJID), .login(let bareJID):
            return bareJID
        case .registration:
            return nil
        }
    }
}

enum XMPPConnectionState: Equatable, Sendable {
    case stopped
    case connecting
    case authenticating
    case sessionReady
    case synchronizing
    case ready
    case suspended
    case reconnecting(attempt: UInt32, retryInMilliseconds: UInt32)
    case failed(XMPPError)
}

enum RosterSubscription: Equatable, Sendable {
    case none
    case to
    case from
    case both
}

enum RosterAsk: Equatable, Sendable {
    case none
    case subscribe
}

struct RosterContactSnapshot: Comparable, Equatable, Identifiable, Sendable {
    let jid: BareJID
    let name: String?
    let subscription: RosterSubscription
    let ask: RosterAsk
    let approved: Bool
    let groups: [String]

    var id: BareJID {
        jid
    }

    static func < (lhs: RosterContactSnapshot, rhs: RosterContactSnapshot) -> Bool {
        let lhsValue = lhs.name ?? lhs.jid.rawValue
        let rhsValue = rhs.name ?? rhs.jid.rawValue
        return lhsValue.localizedCaseInsensitiveCompare(rhsValue) == .orderedAscending
    }
}

struct RosterSnapshot: Equatable, Sendable {
    let revision: UInt64
    let version: String?
    let items: [RosterContactSnapshot]
}

enum PresenceShow: Equatable, Sendable {
    case available
    case chat
    case away
    case extendedAway
    case doNotDisturb
}

struct PresenceResourceSnapshot: Equatable, Identifiable, Sendable {
    let fullJID: String
    let resource: String
    let show: PresenceShow
    let status: String?
    let priority: Int
    let capabilitiesNode: String?
    let capabilitiesVersion: String?
    let capabilitiesHash: String?
    let updatedAt: Date

    var id: String {
        fullJID
    }
}

struct PresenceContactSnapshot: Equatable, Identifiable, Sendable {
    let jid: BareJID
    let selectedFullJID: String?
    let show: PresenceShow
    let status: String?
    let priority: Int
    let resources: [PresenceResourceSnapshot]
    let updatedAt: Date

    var id: BareJID {
        jid
    }

    var isAvailable: Bool {
        !resources.isEmpty
    }
}

struct PresenceRosterSnapshot: Equatable, Sendable {
    let revision: UInt64
    let contacts: [PresenceContactSnapshot]
}

struct NickSnapshot: Equatable, Sendable {
    let jid: BareJID
    let value: String?
}

struct AvatarSnapshot: Equatable, Sendable {
    enum Source: Equatable, Sendable {
        case pep
        case vCard
        case unknown
    }

    let jid: BareJID
    let hash: String?
    let mimeType: String?
    let source: Source
    let byteCount: Int
    let width: UInt32
    let height: UInt32
    let data: Data
}

struct AvatarPublish: Equatable, Sendable {
    let data: Data
    let mimeType: String
    let width: UInt32
    let height: UInt32
}

struct VCardSnapshot: Equatable, Sendable {
    let jid: BareJID
    let fullName: String?
    let nickname: String?
}

struct VCardUpdate: Equatable, Sendable {
    let fullName: String?
    let nickname: String?
}

struct BookmarkSnapshot: Equatable, Identifiable, Sendable {
    let roomJID: BareJID
    let name: String?
    let autojoin: Bool
    let nick: String?
    let password: String?
    let extensionsXML: String?

    var id: BareJID {
        roomJID
    }
}

struct BookmarkUpdate: Equatable, Sendable {
    let roomJID: BareJID
    let name: String?
    let autojoin: Bool
    let nick: String?
    let password: String?
    let extensionsXML: String?
}

struct CertificateChallenge: Equatable, Sendable {
    enum TLSMode: Equatable, Sendable {
        case startTLS
        case directTLS
    }

    let id: UInt64
    let domain: String
    let host: String
    let port: UInt16
    let tlsMode: TLSMode
    let verifyResult: Int32
    let verifyError: String?
    let problems: [String]
    let subjectSummary: String?
    let issuerSummary: String?
    let serialHex: String?
    let notBefore: String?
    let notAfter: String?
    let fingerprintSHA256: String
    let subjectAlternativeNames: [String]
}

struct RegistrationMedia: Equatable, Sendable {
    let mimeType: String
    let uri: String
    let data: Data?
}

struct RegistrationField: Equatable, Sendable {
    let variable: String
    let type: String
    let label: String?
    let description: String?
    let required: Bool
    let hidden: Bool
    let fixed: Bool
    let values: [String]
    let media: [RegistrationMedia]
}

struct RegistrationChallenge: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case form
        case outOfBand
        case unknown
    }

    let kind: Kind
    let title: String?
    let instructions: String?
    let outOfBandURL: URL?
    let outOfBandDescription: String?
    let fields: [RegistrationField]
}

struct RegistrationSuccess: Equatable, Sendable {
    let jid: String?
    let username: String?
}
