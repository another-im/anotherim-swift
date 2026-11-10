import Foundation

/// "Keep history on the server" (XEP-0441 MAM Preferences; anotherim-js
/// state/server-history.ts): whether each account's server archives its
/// messages at all. Off is the archive's default `never`, the lists passed
/// back as they were, so other devices and a new sign-in cannot catch up on
/// what they missed; on is `always`. What is in the archive already stays.
///
/// One switch for every account that is online and whose server lets the
/// preferences be read; asked when the privacy page shows, never on its own.
/// An account whose server refuses (feature-not-implemented) or that is not
/// connected is simply not covered, and with none covered the row is absent;
/// one that comes online while the page shows is asked then.
@MainActor
final class ServerHistory: ObservableObject {
    /// What each covered account's archive answered, by bare JID.
    @Published private(set) var prefs: [String: TackyTypes.MamPrefs] = [:]
    @Published var errorMessage: String?

    private let runtime: XMPPRuntime?
    private var generation = 0

    init(runtime: XMPPRuntime?) {
        self.runtime = runtime
    }

    convenience init(appEnv: AppEnvironment) {
        self.init(runtime: try? appEnv.xmppRuntime())
    }

    /// The accounts the switch covers.
    var accounts: [String] {
        prefs.keys.sorted()
    }

    /// On while every covered account archives (`always` or `roster`).
    var keeps: Bool {
        prefs.values.allSatisfy { $0.default != .never }
    }

    /// Ask each online account's archive, all at once so one slow server
    /// does not hold the row back; the others drop out. A newer load wins.
    func load(accounts: [BareJID]) async {
        guard let runtime else { return }
        generation += 1
        let asked = generation
        let answered = await withTaskGroup(of: (String, TackyTypes.MamPrefs)?.self) { group in
            for account in accounts {
                group.addTask {
                    guard await runtime.state(for: account).permitsOnlineActions,
                          let answer = try? await runtime.api.mamPrefs(account.rawValue)
                    else { return nil }
                    return (account.rawValue, answer)
                }
            }
            var answered: [String: TackyTypes.MamPrefs] = [:]
            for await case let (acc, answer)? in group {
                answered[acc] = answer
            }
            return answered
        }
        guard asked == generation else { return }
        prefs = answered
    }

    /// Ask again each time an account comes online, for as long as the
    /// page shows: one opened while connecting would otherwise never show
    /// the row. `accounts` is read at each.
    func reloadWhenReady(accounts: @escaping @MainActor () -> [BareJID]) async {
        guard let runtime else { return }
        let readies = await runtime.events { $0.kind == .connectionState(.ready) }
        for await _ in readies {
            await load(accounts: accounts())
        }
    }

    /// Turn the archive on or off for every covered account, each written
    /// at once and put back as it was if its server refuses.
    func setKeep(_ on: Bool) async {
        guard let runtime else { return }
        let wanted: TackyTypes.MamDefault = on ? .always : .never
        var failure: String?
        for acc in accounts {
            guard let now = prefs[acc], (now.default != .never) != on else { continue }
            var optimistic = now
            optimistic.default = wanted
            prefs[acc] = optimistic
            do {
                prefs[acc] = try await runtime.api.mamSetPrefs(acc, default: wanted, always: now.always, never: now.never)
            } catch {
                prefs[acc] = now
                failure = failure ?? XMPPError.from(error).message
            }
        }
        if let failure {
            errorMessage = String(
                localized: "Privacy.serverHistory.error",
                defaultValue: "Could not change the server’s history: \(failure)"
            )
        }
    }
}
