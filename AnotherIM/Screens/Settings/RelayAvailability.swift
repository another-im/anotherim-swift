import Foundation

/// Whether the online accounts' servers have a relay for "Hide my IP address
/// from contacts" (`ice_relay_only`; anotherim-js state/relay-only.ts): on,
/// a call goes only through a TURN service the server lists (XEP-0215), and
/// fails where it lists none rather than go direct. Asked when the privacy
/// page shows, never on its own, so the row can say when the switch would
/// leave calls dead.
@MainActor
final class RelayAvailability: ObservableObject {
    /// What the online accounts' servers offer: every one a relay, some,
    /// none, or not known yet (no account online, or not asked).
    enum Cover: Equatable {
        case all, some, none, unknown
    }

    @Published private(set) var cover: Cover = .unknown

    private let runtime: XMPPRuntime?
    private var generation = 0

    init(runtime: XMPPRuntime?) {
        self.runtime = runtime
    }

    convenience init(appEnv: AppEnvironment) {
        self.init(runtime: try? appEnv.xmppRuntime())
    }

    /// Ask each online account's server at once; a server that answers
    /// nothing lists no relay. A newer load wins.
    func load(accounts: [BareJID]) async {
        guard let runtime else { return }
        generation += 1
        let asked = generation
        let answers = await withTaskGroup(of: Bool?.self) { group in
            for account in accounts {
                group.addTask {
                    guard await runtime.state(for: account).permitsOnlineActions else { return nil }
                    guard let reply = try? await runtime.api.extdiscoFetch(account.rawValue) else { return false }
                    return Self.hasTurn(reply)
                }
            }
            var answers: [Bool] = []
            for await case let answer? in group {
                answers.append(answer)
            }
            return answers
        }
        guard asked == generation else { return }
        cover = Self.cover(answers)
    }

    /// Whether `extdisco fetch`'s answer holds a TURN service.
    nonisolated static func hasTurn(_ reply: JSONValue) -> Bool {
        let urls: [String]
        if let list = reply.array {
            urls = list.map(\.stringValue)
        } else {
            urls = reply.stringValue
                .split(whereSeparator: \.isWhitespace)
                .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "{}")) }
        }
        return urls.contains { $0.hasPrefix("turn:") || $0.hasPrefix("turns:") }
    }

    /// One answer per online account.
    nonisolated static func cover(_ turn: [Bool]) -> Cover {
        if turn.isEmpty { return .unknown }
        if turn.allSatisfy(\.self) { return .all }
        return turn.contains(true) ? .some : .none
    }
}
