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
/// a restart, so a cold start is in use without a word.
///
/// The `send_idle` switch is read when the app leaves: off, nothing is sent
/// (and a stamp sent before it was turned off is cleared on the return). On
/// a live call the app is in use though in the background: no stamp.
@MainActor
final class IdleReport {
    static let shared = IdleReport()

    /// The accounts a stamp went to and has not been cleared for.
    private(set) var stamped: Set<String> = []

    init() {}

    /// The app went to the background: stamp this environment's enabled
    /// accounts, before their sockets are suspended.
    func wentAway(_ env: AppEnvironment, at date: Date) async {
        guard env.isStoreOpen, let api = try? env.api() else { return }
        await wentAway(
            at: date,
            accounts: env.accounts.filter(\.enabled).map(\.bareJID.rawValue),
            sharing: env.privacySettings.isOn(.shareLastActive),
            inCall: env.calls?.hasLiveCall == true,
            api: api
        )
    }

    /// Stamp `accounts` with `date`, unless the switch is off or a call is
    /// live.
    func wentAway(at date: Date, accounts: [String], sharing: Bool, inCall: Bool, api: TackyAPI) async {
        guard sharing, !inCall else { return }
        let since = Self.microseconds(date)
        stamped.formUnion(accounts)
        for acc in accounts {
            // Back in front meanwhile (a quick return): the rest stays unsaid.
            guard stamped.contains(acc) else { continue }
            await api.presenceSetIdle(acc, sinceMicroseconds: since)
        }
    }

    /// In use again, the sockets resumed: clear what was stamped.
    func cameBack(_ env: AppEnvironment) async {
        guard let api = try? env.api() else { return }
        await cameBack(api: api)
    }

    func cameBack(api: TackyAPI) async {
        guard !stamped.isEmpty else { return }
        let accounts = stamped
        stamped = []
        for acc in accounts.sorted() {
            await api.presenceSetIdle(acc, sinceMicroseconds: 0)
        }
    }

    /// libtacky's `timestamp_us`.
    nonisolated static func microseconds(_ date: Date) -> Int64 {
        Int64((date.timeIntervalSince1970 * 1_000_000).rounded())
    }
}
