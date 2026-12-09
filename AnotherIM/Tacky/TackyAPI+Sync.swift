import Foundation

// the account's sync store (`sync`, libtacky docs/protocol/sync-0.md): values the app keeps for the
// account's own devices under the keys every client of the user shares (§7.1). libtacky reads none of them

extension TackyAPI {
    /// the namespace of the keys every client of the user reads and writes
    static let syncShared = "shared"

    /// a page of the shared keys, in key order; `after` is the page before's `last`
    func syncList(_ acc: String, after: String? = nil, max: Int) async throws -> TackyTypes.SyncPage {
        try await backend.call(TackyWire.Sync.list(acc: acc, ns: Self.syncShared, after: after, max: max))
    }

    /// kept here at once and sent to the account's other devices; answers the entry as stamped
    @discardableResult
    func syncSet(_ acc: String, key: String, value: String) async throws -> TackyTypes.SyncEntry {
        try await backend.call(TackyWire.Sync.set(acc: acc, key: key, ns: Self.syncShared, value: value))
    }

    /// a tombstone every device of the account takes; nothing for an absent key
    @discardableResult
    func syncDelete(_ acc: String, key: String) async throws -> TackyTypes.SyncEntry {
        try await backend.call(TackyWire.Sync.delete(acc: acc, key: key, ns: Self.syncShared))
    }
}
