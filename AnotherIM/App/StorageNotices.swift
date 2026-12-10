import Foundation

/// What the store tells about itself that the person should see (libtacky 1.3.5+):
///
/// - `foundPlaintext`: this start found accounts.db plaintext beside its keyrings, which libtacky moved
///   aside, never deleted (`storage <FoundPlaintext>`, `storage info` foundPlaintext). The app keeps its
///   store encrypted, so the root goes to the lock setup, which encrypts again; the person is told,
///   since the accounts' own stores under the old keys stay unreadable unless the keyrings are put back
///   by hand.
/// - `upgrades`: an account's store doing its one-time work after an upgrade (`storage <Upgrading>`,
///   `<Upgraded>`), one full read of its history per piece; the account starts once it is over.
@MainActor
final class StorageNotices: ObservableObject {
    /// one account's one-time work: `done` of `total` pieces, `step` libtacky's word for the piece
    struct Upgrade: Equatable, Sendable {
        let done: Int
        let total: Int
        let step: String

        /// 0...1 for a bar; 0 before the first piece is done
        var fraction: Double {
            total > 0 ? min(Double(done) / Double(total), 1) : 0
        }
    }

    @Published private(set) var foundPlaintext = false
    /// the keyring files libtacky moved aside, as it named them
    @Published private(set) var movedKeyrings: [String] = []
    @Published private(set) var upgrades: [BareJID: Upgrade] = [:]

    private var eventsTask: Task<Void, Never>?

    deinit {
        eventsTask?.cancel()
    }

    /// whether any account's store is still at its one-time work
    var isUpgrading: Bool {
        !upgrades.isEmpty
    }

    /// the work of every account together, 0...1
    var upgradeFraction: Double {
        let total = upgrades.values.reduce(0) { $0 + max($1.total, 1) }
        guard total > 0 else { return 0 }
        return Double(upgrades.values.reduce(0) { $0 + min($1.done, max($1.total, 1)) }) / Double(total)
    }

    func start(runtime: XMPPRuntime) {
        guard eventsTask == nil else { return }
        eventsTask = Task { @MainActor [weak self] in
            let events = await runtime.events(where: StorageNotices.wants)
            for await event in events {
                guard let self else { return }
                handle(event)
            }
        }
    }

    nonisolated static func wants(_ event: XMPPEvent) -> Bool {
        switch event.kind {
        case .storageFoundPlaintext, .storageUpgrading, .storageUpgraded, .accountRemoved, .storageDestroyed:
            return true

        default:
            return false
        }
    }

    func handle(_ event: XMPPEvent) {
        switch event.kind {
        case .storageFoundPlaintext(let keyrings):
            foundPlaintext = true
            movedKeyrings = keyrings

        case .storageUpgrading(let done, let total, let step):
            guard let account = event.account else { return }
            let upgrade = Upgrade(done: done, total: total, step: step)
            if upgrades[account] != upgrade { upgrades[account] = upgrade }

        case .storageUpgraded, .accountRemoved:
            guard let account = event.account, upgrades[account] != nil else { return }
            upgrades[account] = nil

        case .storageDestroyed:
            plaintextHandled()
            upgrades = [:]

        default:
            break
        }
    }

    /// what `storage info` says at a start that found the store plaintext
    func take(_ info: StorageLockInfo) {
        if info.foundPlaintext, !foundPlaintext { foundPlaintext = true }
    }

    /// the store is encrypted again (the lock set up) or gone: nothing to tell any more
    func plaintextHandled() {
        if foundPlaintext { foundPlaintext = false }
        if !movedKeyrings.isEmpty { movedKeyrings = [] }
    }

    /// the line the lock setup shows while `foundPlaintext`
    nonisolated static var foundPlaintextText: String {
        String(
            localized: "Storage.foundPlaintext",
            defaultValue: "The app's data was found unencrypted. Set up the lock to encrypt it again. Messages kept under the old keys cannot be read on this device."
        )
    }
}
