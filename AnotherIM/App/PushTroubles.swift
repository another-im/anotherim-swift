import Foundation

/// Why an account's messages, or its calls alone, may not arrive while the app is closed.
enum PushTrouble: Equatable, Sendable {
    /// the account's server has no push at all (XEP-0357)
    case noPush
    /// the messages' registration was refused, `reason` in the server's words, whatever became of the calls' one
    case refused(reason: String)
    /// the calls' registration alone was refused (PushKit): mod_apush tells the messages' one of no call
    case callsRefused(reason: String)

    /// whether asking again can help
    var isRefusal: Bool {
        self != .noPush
    }
}

/// The accounts whose push registration does not stand (libtacky 1.5 `push <Refused>`, `<Accepted>`, `target_states`).
/// A refusal for good shows at once, one that may pass after `patience`. The events only say when to look:
/// `target_states` is the answer, but for a refused register command, which declares no target.
@MainActor
final class PushTroubles: ObservableObject {
    /// what the backend knows of an account's push now, without the targets' nodes, which are secret
    struct Standing: Sendable {
        struct Target: Sendable {
            let isPublic: Bool
            let isCalls: Bool
            let state: String
            let refusal: Refusal?
        }

        /// `push supported`: unknown, unsupported, supported
        let support: String
        let targets: [Target]
        /// APNs gave this device a token; without one nothing is declared, and the server is not to blame
        let hasToken: Bool
    }

    struct Refusal: Equatable, Sendable {
        let isDefinitive: Bool
        let reason: String
    }

    static let patience: TimeInterval = 600
    private static let looksInARow = 6
    private static let lookAgain: TimeInterval = 10
    private static let answerWait: TimeInterval = 30

    @Published private(set) var troubles: [BareJID: PushTrouble] = [:]
    /// asked again by the person, the answer not here yet
    @Published private(set) var asking: Set<BareJID> = []

    /// an account's messages or its calls, registered apart
    private struct Part: Hashable {
        let account: BareJID
        let isCalls: Bool
    }

    private var refusedRegisters: [BareJID: Refusal] = [:]
    private var failingSince: [Part: Date] = [:]
    /// the reasons to show, by part
    private var refusedParts: [Part: String] = [:]
    private var looks: [BareJID: Task<Void, Never>] = [:]
    /// nil: the account is off, or the store is shut
    private let read: @MainActor (BareJID) async throws -> Standing?
    private let askAgain: @MainActor (BareJID) async -> Void
    private let now: () -> Date
    private let sleep: @MainActor (TimeInterval) async throws -> Void

    init(
        now: @escaping () -> Date = { Date() },
        sleep: @escaping @MainActor (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) },
        read: @escaping @MainActor (BareJID) async throws -> Standing?,
        askAgain: @escaping @MainActor (BareJID) async -> Void
    ) {
        self.now = now
        self.sleep = sleep
        self.read = read
        self.askAgain = askAgain
    }

    /// `push <Refused>` and `<Accepted>`
    func handle(_ event: XMPPEvent) {
        guard let account = event.account else { return }
        switch event.kind {
        case .pushRefused(let refusal) where refusal.step == "register":
            refusedRegisters[account] = Refusal(isDefinitive: refusal.definitive, reason: refusal.reason)

        case .pushAccepted(let acceptance) where acceptance.public:
            refusedRegisters[account] = nil

        default:
            break
        }
        asking.remove(account)
        look(account)
    }

    /// Reads how the account's push stands, again for a while until the server has answered: after an unlock libtacky
    /// tells of no acceptance.
    func look(_ account: BareJID) {
        looks[account]?.cancel()
        looks[account] = Task { [weak self, sleep] in
            for turn in 0 ..< Self.looksInARow {
                if turn > 0 {
                    do { try await sleep(Self.lookAgain) } catch { return }
                }
                guard let self, let standing = try? await read(account), !Task.isCancelled else { return }
                if take(standing, account: account) { return }
            }
        }
    }

    func tryAgain(_ accounts: [BareJID]) {
        for account in accounts where asking.insert(account).inserted {
            Task {
                await askAgain(account)
                // offline nothing answers
                try? await sleep(Self.answerWait)
                asking.remove(account)
            }
        }
    }

    /// The account was turned off or removed.
    func forget(_ account: BareJID) {
        looks.removeValue(forKey: account)?.cancel()
        refusedRegisters[account] = nil
        clear(account)
        asking.remove(account)
        show(nil, account)
    }

    func forgetAll() {
        Set(looks.keys).union(troubles.keys).forEach(forget)
    }

    /// Whether every answer is in. While one is not, what was shown last stays.
    private func take(_ standing: Standing, account: BareJID) -> Bool {
        if standing.support == "unsupported" {
            clear(account)
            show(standing.hasToken ? .noPush : nil, account)
            return true
        }
        let messages = standing.targets.filter { !$0.isCalls }
        if messages.contains(where: { !$0.isPublic || $0.state == "registered" }) { refusedRegisters[account] = nil }
        let isUnknown = standing.support == "unknown"
        let messagesWait = judge(Part(account: account, isCalls: false), messages, refusedRegisters[account], isUnknown: isUnknown)
        let callsWait = judge(Part(account: account, isCalls: true), standing.targets.filter(\.isCalls), nil, isUnknown: isUnknown)
        if let reason = refusedParts[Part(account: account, isCalls: false)] {
            show(.refused(reason: reason), account)
        } else if let reason = refusedParts[Part(account: account, isCalls: true)] {
            show(.callsRefused(reason: reason), account)
        } else if !isUnknown || troubles[account] != .noPush {
            show(nil, account)
        }
        return !messagesWait && !callsWait
    }

    /// Whether an answer is still to come for the part.
    private func judge(_ part: Part, _ targets: [Standing.Target], _ refusedRegister: Refusal?, isUnknown: Bool) -> Bool {
        let waits = isUnknown || targets.contains { $0.state == "pending" }
        let refusals = targets.compactMap(\.refusal) + [refusedRegister].compactMap { $0 }
        if let refusal = refusals.first(where: \.isDefinitive) ?? refusals.first {
            let since = failingSince[part] ?? now()
            failingSince[part] = since
            if refusal.isDefinitive || now().timeIntervalSince(since) >= Self.patience { refusedParts[part] = refusal.reason }
        } else if !waits {
            clear(part)
        }
        return waits
    }

    private func clear(_ account: BareJID) {
        clear(Part(account: account, isCalls: false))
        clear(Part(account: account, isCalls: true))
    }

    private func clear(_ part: Part) {
        failingSince[part] = nil
        refusedParts[part] = nil
    }

    private func show(_ trouble: PushTrouble?, _ account: BareJID) {
        if troubles[account] != trouble { troubles[account] = trouble }
    }
}

extension PushTroubles.Standing.Target {
    /// `callsNode`: the PushKit token
    init(_ target: TackyTypes.PushTargetState, callsNode: String?) {
        isCalls = target.node == callsNode
        isPublic = target.public
        state = target.state
        refusal = target.state == "refused" ? .init(isDefinitive: target.definitive == true, reason: target.reason ?? target.condition ?? "") : nil
    }
}
