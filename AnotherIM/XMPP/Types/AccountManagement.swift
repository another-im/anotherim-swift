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
    let features: [String]
}
