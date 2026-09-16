import Foundation

enum BlockingSupport: Equatable {
    case unknown
    case unsupported
    case supported
}

struct BlockingSnapshot: Equatable {
    let support: BlockingSupport
    let ready: Bool
    let pending: Bool
    let error: XMPPError?
    let jids: [String]
}

struct ServerCapabilitiesSnapshot: Equatable {
    let ready: Bool
    let pending: Bool
    let error: XMPPError?
    let identities: [ServerIdentitySnapshot]
    let features: [String]
}

struct ServerIdentitySnapshot: Equatable, Identifiable {
    let category: String
    let type: String
    let name: String?
    let language: String?

    var id: String {
        [category, type, name ?? "", language ?? ""].joined(separator: "\u{1f}")
    }
}

struct SoftwareVersionResult: Equatable {
    let operationID: XMPPOperationID
    let error: XMPPError?
    let jid: String
    let name: String?
    let version: String?
    let os: String?
}

struct ServerEndpointSnapshot: Equatable {
    let host: String
    let port: UInt16
    let tlsMode: CertificateChallenge.TLSMode
}
