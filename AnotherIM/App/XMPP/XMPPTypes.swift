import AnotherXMPPC
import Foundation

struct BareJID: Hashable, Identifiable, Sendable {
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

        let bare = String(cString: bareBuffer)
        let full = String(cString: fullBuffer)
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
