import Foundation
import UIKit

/// "Share when I was last active" (XEP-0319, anotherim-js state/idle.ts):
/// our presence says since when we have not used the app, so contacts see
/// "last seen" rather than a phone that looks online all day.
///
/// The web watches the page for a five-minute pause; an iOS app is in use
/// exactly while it is in front, so the moment it goes to the background is
/// the idle time and its return clears it. The background notification is
/// heard here rather than in the scene's lifecycle code, and the stamp is a
/// notify sent at once, so it is on the wire ahead of the sockets' suspend,
/// which waits on the store's relock first; a stream the server holds for
/// XEP-0198 resumption then shows contacts the stamp. libtacky keeps none
/// across a restart, so a cold start is in use without a word.
///
/// The `send_idle` switch is read when the app leaves: off, nothing is sent
/// (and a stamp sent before it was turned off is cleared on the return).
@MainActor
final class IdleReport {
    static let shared = IdleReport()

    private weak var env: AppEnvironment?
    /// The accounts a stamp went to and has not been cleared for.
    private var stamped: Set<String> = []
    private var observers: [NSObjectProtocol] = []

    private init() {}

    /// Report for this environment from now on; the store is open.
    func attach(_ env: AppEnvironment) {
        self.env = env
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { IdleReport.shared.wentAway(at: .now) }
            },
            center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { IdleReport.shared.cameBack() }
            }
        ]
    }

    /// Stamp every enabled account with `date`, unless the switch is off.
    func wentAway(at date: Date) {
        guard let env, env.isStoreOpen, env.privacySettings.isOn(.shareLastActive), let api = try? env.api() else { return }
        let since = Self.microseconds(date)
        let accounts = env.accounts.filter(\.enabled).map(\.bareJID.rawValue)
        stamped.formUnion(accounts)
        Task {
            for acc in accounts {
                await api.presenceSetIdle(acc, sinceMicroseconds: since)
            }
        }
    }

    /// In use again: clear what was stamped.
    func cameBack() {
        guard !stamped.isEmpty, let env, let api = try? env.api() else { return }
        let accounts = stamped
        stamped = []
        Task {
            for acc in accounts.sorted() {
                await api.presenceSetIdle(acc, sinceMicroseconds: 0)
            }
        }
    }

    /// libtacky's `timestamp_us`.
    nonisolated static func microseconds(_ date: Date) -> Int64 {
        Int64((date.timeIntervalSince1970 * 1_000_000).rounded())
    }
}
