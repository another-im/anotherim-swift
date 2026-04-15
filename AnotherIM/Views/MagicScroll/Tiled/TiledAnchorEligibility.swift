import Foundation

public enum TiledAnchorEligibility: Equatable {
    case notEligible
    case eligible(AnyHashable)
}

public protocol TiledAnchorEligible {
    var tiledAnchorEligibility: TiledAnchorEligibility { get }
}
