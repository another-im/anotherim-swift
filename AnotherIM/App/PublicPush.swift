import Foundation

/// Push for accounts whose server has no App Server that can reach this app:
/// push.another.im's public path (apushd PROTOCOL-register-0.md; anotherim-js
/// docs/push.md, "Other servers, through push.another.im"). libtacky's `push
/// set_public_target` runs the register command there and declares the target
/// with the secret, the module and the account's tag; no PushKit token. The
/// envelope key and the wish for read pushes and for calls go with it as
/// `options`, which libtacky sends, with the mute lists, only to a server that
/// says it runs a mod_apush (`https://ns.another.im/push/apush/0`): that one
/// seals a summary as our own servers do; to any other server they never
/// leave the device.
/// libtacky keeps the target and enables it on every fresh session, so the
/// command runs only for a new token or key, or once a day. A refused command
/// is libtacky's to tell and ours to ask again (`retry`).
@MainActor
final class PublicPush {
    enum Way: Equatable {
        /// push.another.im is the account's server's own, and that server runs a mod_apush: names, counts, calls
        case own
        case `public`
        /// the server's services, or whether it runs a mod_apush, are not known yet
        case undecided
    }

    /// The domain push.another.im belongs to.
    static let homeDomain = "another.im"
    static let renewal: TimeInterval = 24 * 3600
    private static let firstDelay: TimeInterval = 60
    private static let longestDelay: TimeInterval = 3600

    private(set) var tags: AppPushTags
    private let save: (AppPushTags) -> Void
    /// the services of each account's server, as this session's sweep found them
    private var swept: [String: [String]] = [:]
    /// whether each account's server runs a mod_apush, as it said since that sweep
    private var runsApush: [String: Bool] = [:]
    /// after a failure: when the next try may go, and the delay it waited
    private var backoff: [String: (until: Date, delay: TimeInterval)] = [:]
    private var inFlight: Set<String> = []
    /// the token of each account's newest try: an older one's late answer changes nothing
    private var newest: [String: String] = [:]
    /// the wait for each account's next try
    private var retries: [String: Task<Void, Never>] = [:]
    /// Asked for an account whose registration is to be tried again: a refusal
    /// waited out, or a target declared over the account's own.
    var retry: (@MainActor (_ account: String) -> Void)?
    private let sleep: @MainActor (TimeInterval) async throws -> Void

    init(
        tags: AppPushTags = .load(),
        sleep: @escaping @MainActor (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) },
        save: @escaping (AppPushTags) -> Void
    ) {
        self.tags = tags
        self.sleep = sleep
        self.save = save
    }

    static func isHome(_ account: String) -> Bool {
        guard let domain = account.split(separator: "@").last?.split(separator: "/").first?.lowercased() else { return false }
        return domain == homeDomain || domain.hasSuffix("." + homeDomain)
    }

    /// `search <Services>`: the sweep of the account's server is over.
    func note(services: [String], account: String) {
        let key = account.lowercased()
        swept[key] = services.map { $0.lowercased() }
        runsApush[key] = nil
    }

    func isSwept(_ account: String) -> Bool {
        swept[account.lowercased()] != nil
    }

    /// A server elsewhere that has push.another.im as its own is asked whether
    /// it runs a mod_apush: `push set_target` sends the envelope key and the
    /// mute lists unasked, and only a mod_apush keeps them from the App Server.
    /// The question is the app's: `push support` answers false both for a no
    /// and for no answer yet.
    func askServer(_ account: String, api: TackyAPI, now: Date = Date()) async {
        let key = account.lowercased()
        guard hasOwnService(key), runsApush[key] == nil, inFlight.insert(key).inserted else { return }
        defer { inFlight.remove(key) }
        do {
            runsApush[key] = try await api.discoInfo(account, jid: account).features.contains(AppPushConfiguration.apushFeature)
        } catch {
            // before the sweep there may be no session: the sweep asks again
            guard swept[key] != nil, hasOwnService(key) else { return }
            backOff(key, now: now)
        }
    }

    private func hasOwnService(_ key: String) -> Bool {
        !Self.isHome(key) && (tags.own.contains(key) || swept[key]?.contains(AppPushConfiguration.serviceJID) == true)
    }

    func way(of account: String) -> Way {
        if Self.isHome(account) { return .own }
        let key = account.lowercased()
        guard hasOwnService(key) else { return swept[key] == nil ? .undecided : .public }
        guard let runsApush = runsApush[key] else { return .undecided }
        // `register` withdraws the target an older build declared the own way
        guard runsApush else { return .public }
        if !tags.own.contains(key) {
            change {
                $0.forget(account: key)
                $0.own.append(key)
            }
        }
        return .own
    }

    /// Whether the register command is due: a new token, module or envelope
    /// key, a day since the last, and no failure still waited out.
    func isDue(_ account: String, node: String, module: String, envelopeKey: String? = nil, now: Date = Date()) -> Bool {
        let key = account.lowercased()
        if let wait = backoff[key], now < wait.until { return false }
        guard let entry = tags.accounts[key], entry.node == node, entry.module == module, entry.envelopeKey == envelopeKey,
              let at = entry.registeredAt
        else { return true }
        // a clock set back counts as due
        return abs(now.timeIntervalSince(at)) >= Self.renewal
    }

    /// Registers the APNs token when that is due, with the envelope key when
    /// there is one (nil: the bare target, as a stock server takes it). Throws
    /// what refused it. Returns whether it registered.
    @discardableResult
    func register(
        _ account: String, node: String, module: String, envelopeKey: String? = nil, api: TackyAPI, now: Date = Date()
    ) async throws -> Bool {
        let key = account.lowercased()
        guard isDue(key, node: node, module: module, envelopeKey: envelopeKey, now: now) else { return false }
        // written first: a push may come before the answer does
        var tag = ""
        change { tag = $0.entry(account: key).tag }
        // by the tag too: an account turned off and on again has a new one, and does not wait for the old one's answer
        let flight = "\(key) \(node) \(tag)"
        guard inFlight.insert(flight).inserted else { return false }
        defer { inFlight.remove(flight) }
        newest[key] = node
        if tags.own.contains(key) {
            // first, not replaced by the answer: a refused command would leave the key and the mute lists going out
            await api.pushRemoveTarget(account, serviceJID: AppPushConfiguration.serviceJID, node: node)
            change { $0.own.removeAll { $0 == key } }
        }
        do {
            try await api.pushSetPublicTarget(
                account,
                serviceJID: AppPushConfiguration.serviceJID,
                node: node,
                module: module,
                tag: tag,
                options: envelopeKey.map(AppPushConfiguration.publicOptions) ?? [:]
            )
        } catch {
            // turned off or removed meanwhile, which libtacky answers as an error, or a token replaced since: no
            // refusal of what stands now
            guard tags.accounts[key]?.tag == tag, newest[key] == node else { return false }
            backOff(key, now: now)
            throw error
        }
        guard tags.accounts[key]?.tag == tag else {
            if tags.own.contains(key) {
                // the server turned out to be ours meanwhile: this target stands over its own, same service and
                // node, which is declared again
                retry?(key)
            } else {
                // turned off or removed meanwhile
                await api.pushRemoveTarget(account, serviceJID: AppPushConfiguration.serviceJID, node: node)
            }
            return false
        }
        // a token replaced since: its target was removed, and the newer try writes its own
        guard newest[key] == node else { return false }
        backoff[key] = nil
        retries.removeValue(forKey: key)?.cancel()
        change {
            $0.accounts[key]?.node = node
            $0.accounts[key]?.module = module
            $0.accounts[key]?.envelopeKey = envelopeKey
            $0.accounts[key]?.registeredAt = now
        }
        return true
    }

    /// The person asks: neither a failure being waited out nor the day since the last command holds the next try.
    func askAgain(_ account: String) {
        let key = account.lowercased()
        backoff[key]?.until = .distantPast
        change { $0.accounts[key]?.registeredAt = nil }
    }

    private func backOff(_ key: String, now: Date) {
        let delay = min((backoff[key]?.delay ?? Self.firstDelay / 2) * 2, Self.longestDelay)
        backoff[key] = (now.addingTimeInterval(delay), delay)
        retryLater(key, after: delay)
    }

    /// Nothing else asks again within a session: libtacky leaves a refused
    /// register command to its host, and the server's services are told once.
    private func retryLater(_ key: String, after delay: TimeInterval) {
        retries[key]?.cancel()
        retries[key] = Task { [weak self, sleep] in
            do { try await sleep(delay) } catch { return }
            guard let self, !Task.isCancelled, backoff[key] != nil else { return }
            retries[key] = nil
            // waited out whatever the clock says now; the delay stays, for the next one to double
            backoff[key]?.until = .distantPast
            retry?(key)
        }
    }

    func forget(account: String) {
        let key = account.lowercased()
        swept[key] = nil
        runsApush[key] = nil
        backoff[key] = nil
        newest[key] = nil
        retries.removeValue(forKey: key)?.cancel()
        change { $0.forget(account: key) }
    }

    /// The store the targets were in is gone.
    func forgetAll() {
        swept = [:]
        runsApush = [:]
        backoff = [:]
        newest = [:]
        retries.values.forEach { $0.cancel() }
        retries = [:]
        change { $0 = AppPushTags() }
    }

    private func change(_ edit: (inout AppPushTags) -> Void) {
        var changed = tags
        edit(&changed)
        guard changed != tags else { return }
        tags = changed
        save(changed)
    }
}
