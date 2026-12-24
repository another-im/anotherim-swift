import Foundation

/// "Share when I was last active" (XEP-0319, anotherim-js state/idle.ts):
/// our presence says since when we have not used the app, so contacts see
/// "last seen" rather than a phone that looks online all day.
///
/// The web watches the page for a five-minute pause; an iOS app is in use
/// exactly while it is in front, so the moment it goes to the background is
/// the idle time and its return clears it. Both are driven from the scene's
/// lifecycle code in order with the sockets: the stamp is sent before they
/// are suspended (libtacky's `set_idle` sends our presence at once), so a
/// stream the server holds for XEP-0198 resumption shows contacts the
/// stamp; the clear goes after they are resumed. libtacky keeps none across
/// a restart or a close of the store, so the stamps are kept here, and a
/// background wake says them again (`sayAgain`): it is not the person.
///
/// Each account's `send_idle` is read when the app leaves: off, nothing is
/// sent for it (and a stamp sent before it was turned off is cleared on the
/// return). On a call the person is in, the app is in use though in the
/// background: no stamp. One that only rang here is not the person, and
/// leaves the stamps alone.
@MainActor
final class IdleReport {
    static let shared = IdleReport(defaults: .standard)

    private static let stampsKey = "idle.stamps"

    private let defaults: UserDefaults?
    /// The accounts a stamp went to and has not been cleared for, each with its `timestamp_us`.
    private(set) var stamps: [String: Int64] {
        didSet { defaults?.set(stamps, forKey: Self.stampsKey) }
    }

    /// the person was here since the last stamp: only then is there a new time to say
    private(set) var inUse = false

    /// `defaults` nil keeps the stamps for this object's life only.
    init(defaults: UserDefaults? = nil) {
        self.defaults = defaults
        stamps = defaults?.dictionary(forKey: Self.stampsKey) as? [String: Int64] ?? [:]
    }

    /// The app went to the background: stamp this environment's enabled
    /// accounts, before their sockets are suspended.
    func wentAway(_ env: AppEnvironment, at date: Date) async {
        let read = env.privacySettings.accounts
        let sharing = env.accounts.filter { $0.enabled && env.privacySettings.isOn(.shareLastActive, account: $0.bareJID) }.map(\.bareJID.rawValue)
        // a call declined before the store opened: the accounts stamped last, their choice not read yet
        let unread = stamps.keys.filter { jid in !sharing.contains(jid) && !read.keys.contains { $0.rawValue == jid } }
        await wentAway(
            at: date,
            accounts: sharing + unread.sorted(),
            inCall: env.calls?.isPersonInCall == true,
            api: env.isStoreOpen ? try? env.api() : nil
        )
    }

    /// Stamp `accounts` with `date`, unless the person is in a call; with the store closed (`api` nil) the stamps are only kept.
    func wentAway(at date: Date, accounts: [String], inCall: Bool, api: TackyAPI?) async {
        guard !inCall else { return }
        inUse = false
        let since = Self.microseconds(date)
        stamps.merge(accounts.map { ($0, since) }) { _, new in new }
        for acc in accounts {
            // Back in front meanwhile (a quick return): the rest stays unsaid.
            guard stamps[acc] != nil else { continue }
            await api?.presenceSetIdle(acc, sinceMicroseconds: since)
        }
    }

    /// A background wake is about to connect: the stamps the person left go out as they were.
    func sayAgain(_ env: AppEnvironment) async {
        guard let api = try? env.api() else { return }
        for account in env.accounts where account.enabled {
            // turned off meanwhile on another device
            guard env.privacySettings.accounts[account.bareJID]?.values.sendIdle != false,
                  let since = stamps[account.bareJID.rawValue]
            else { continue }
            await api.presenceSetIdle(account.bareJID.rawValue, sinceMicroseconds: since)
        }
    }

    /// The store is gone, and its accounts with it.
    func forget() {
        stamps = [:]
        inUse = false
    }

    /// In use again, the sockets resumed: clear what was stamped.
    func cameBack(_ env: AppEnvironment) async {
        guard let api = try? env.api() else { return }
        await cameBack(api: api)
    }

    func cameBack(api: TackyAPI) async {
        inUse = true
        guard !stamps.isEmpty else { return }
        let accounts = stamps.keys.sorted()
        stamps = [:]
        for acc in accounts {
            await api.presenceSetIdle(acc, sinceMicroseconds: 0)
        }
    }

    /// libtacky's `timestamp_us`.
    nonisolated static func microseconds(_ date: Date) -> Int64 {
        Int64((date.timeIntervalSince1970 * 1_000_000).rounded())
    }
}
