import Foundation

/// The enabled accounts a list shows, with a stamp that tells an answer asked for under an older set from
/// one asked for under this one.
struct AccountScope {
    private(set) var owners: Set<BareJID> = []
    private(set) var generation: UInt64 = 0

    /// A new set; answers asked for before it are dropped. The new stamp.
    mutating func reset(to owners: [BareJID]) -> UInt64 {
        generation &+= 1
        self.owners = Set(owners)
        return generation
    }

    /// The same set, but answers asked for before now are dropped.
    mutating func invalidate() {
        generation &+= 1
    }

    func contains(_ owner: BareJID) -> Bool {
        owners.contains(owner)
    }

    func isCurrent(_ generation: UInt64) -> Bool {
        generation == self.generation
    }

    func isCurrent(_ generation: UInt64, owner: BareJID) -> Bool {
        isCurrent(generation) && contains(owner)
    }
}
