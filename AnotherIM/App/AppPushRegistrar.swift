import Foundation

/// Which push targets each account has with its apushd, kept in step with
/// the tokens this device has and the service the account's server lists.
///
/// tacky's push module persists every declared target and re-sends them all
/// on each fresh session (push.tcl), but it offers no list of them to the
/// host, so what this device declared is remembered here, per account
/// (`Record`, in the app's defaults): the service and the nodes (the hex
/// tokens). A sync declares what is wanted now and withdraws what was
/// declared before and is not wanted any more -- an old token, the PushKit
/// token on a Mac, a service the account's server no longer lists, or the
/// address every target went to before the service was looked up
/// (`AppPushConfiguration.legacyServiceJID`).
///
/// Every operation runs in turn (`serially`): a token, an unlock, an account
/// coming online and its server's services may all arrive at once.
@MainActor
final class AppPushRegistrar {
    /// What this device last declared for an account.
    struct Record: Codable, Equatable, Sendable {
        var service: String
        var nodes: [String]
    }

    /// A target to withdraw: `push remove_target` names both.
    struct Target: Hashable, Sendable {
        let service: String
        let node: String
    }

    let platform: AppPushConfiguration.Platform
    private(set) var apnsToken: String?
    private(set) var voIPToken: String?
    private var records: [String: Record]
    /// The declaration each account was last sent in this run, so a session
    /// coming up again (tacky re-sends the targets itself) sends nothing new.
    private var declared: [String: String] = [:]
    private var chain: Task<Void, Never>?
    private let defaults: UserDefaults
    private let logger: AppLogger

    private static let recordsKey = "push.targets.v1"

    init(platform: AppPushConfiguration.Platform = .current, defaults: UserDefaults = .standard, logger: AppLogger) {
        self.platform = platform
        self.defaults = defaults
        self.logger = logger
        records = Self.loadRecords(defaults)
    }

    // MARK: - Tokens

    /// The APNs token; true when it changed.
    @discardableResult
    func setAPNsToken(_ hex: String) -> Bool {
        guard hex != apnsToken else { return false }
        apnsToken = hex
        return true
    }

    /// The PushKit token, nil once invalidated; true when it changed. The
    /// Mac keeps none (it registers no PushKit token).
    @discardableResult
    func setVoIPToken(_ hex: String?) -> Bool {
        let value = platform.usesVoIPPush ? hex : nil
        guard value != voIPToken else { return false }
        voIPToken = value
        return true
    }

    var hasTokens: Bool { apnsToken != nil || voIPToken != nil }

    /// The service an account's targets were last declared with.
    func serviceJID(for account: BareJID) -> String? {
        records[Self.key(account)]?.service
    }

    // MARK: - Operations

    /// Declare the account's targets with its service, withdrawing what
    /// went before. `force` declares again even when nothing changed this
    /// run (a new account, a service that moved); `services` is a `search
    /// services` answer already in hand.
    func sync(_ account: BareJID, api: TackyAPI, force: Bool = false, services: [TackyService]? = nil) async {
        await serially { [weak self] in
            await self?.performSync(account, api: api, force: force, services: services)
        }
    }

    /// The account's server listed its services (`search Services`): when
    /// its push service is another than the one its targets went to, they
    /// move.
    func servicesFound(_ account: BareJID, services: [TackyService], api: TackyAPI) async {
        guard let found = AppPushConfiguration.foundServiceJID(in: services, account: account),
              found != records[Self.key(account)]?.service
        else { return }
        logger.log("[push]", .trace, "push service found", ["jid": account.rawValue, "service": found])
        await sync(account, api: api, force: true, services: services)
    }

    /// Withdraw every target of an account being disabled or removed.
    func remove(_ account: BareJID, api: TackyAPI) async {
        await serially { [weak self] in
            await self?.performRemove(account, api: api)
        }
    }

    // MARK: - Planning

    /// What to withdraw before declaring `registrations` at `service`: what
    /// `previous` declared and is not wanted now; with nothing remembered
    /// (an install from before the service was looked up), the same tokens
    /// at the legacy address.
    nonisolated static func staleTargets(previous: Record?, service: String, registrations: [AppPushConfiguration.Registration]) -> [Target] {
        let wanted = Set(registrations.map { Target(service: service, node: $0.node) })
        let before: [Target]
        if let previous {
            before = previous.nodes.map { Target(service: previous.service, node: $0) }
        } else {
            before = registrations.map { Target(service: AppPushConfiguration.legacyServiceJID, node: $0.node) }
        }
        var seen = Set<Target>()
        return before.filter { !wanted.contains($0) && seen.insert($0).inserted }
    }

    /// The service to declare with: the one the walk found, else the one
    /// declared before (a walk not finished yet must not move the targets),
    /// else `push.<domain>`.
    nonisolated static func chooseService(found: String?, previous: Record?, account: BareJID) -> String {
        found ?? previous?.service ?? AppPushConfiguration.fallbackServiceJID(account: account)
    }

    // MARK: - Internals

    private func performSync(_ account: BareJID, api: TackyAPI, force: Bool, services known: [TackyService]?) async {
        let key = Self.key(account)
        let publicKey: String
        do {
            publicKey = try AppPushEncryption.publicKeyBase64()
        } catch {
            logger.log("[push]", .error, "push registration key failed", ["jid": account.rawValue, "error": error.localizedDescription])
            return
        }
        let registrations = AppPushConfiguration.registrations(
            apnsToken: apnsToken,
            voIPToken: voIPToken,
            encryptionPublicKey: publicKey,
            platform: platform
        )
        guard !registrations.isEmpty else { return }

        let services: [TackyService]
        if let known {
            services = known
        } else {
            services = (try? await api.searchServices(account.rawValue)) ?? []
        }
        let previous = records[key]
        let found = AppPushConfiguration.foundServiceJID(in: services, account: account)
        let service = Self.chooseService(found: found, previous: previous, account: account)
        let stale = Self.staleTargets(previous: previous, service: service, registrations: registrations)
        let signature = Self.signature(service: service, registrations: registrations)
        if !force, stale.isEmpty, declared[key] == signature { return }

        for target in stale {
            await api.pushRemoveTarget(account.rawValue, serviceJID: target.service, node: target.node)
            logger.log("[push]", .trace, "stale push target withdrawn", ["jid": account.rawValue, "service": target.service, "token": target.node])
        }
        for registration in registrations {
            await api.pushSetTarget(account.rawValue, serviceJID: service, node: registration.node, options: registration.options)
            #if DEBUG
                AppPushDiagnosticsStore.recordRegistration(
                    registration.isVoIP ? .voIP : .regular,
                    account: "\(account.rawValue) service=\(service)",
                    success: true
                )
            #endif
            logger.log(
                "[push]",
                .trace,
                "push target declared",
                [
                    "calls": registration.options["apushCalls"] ?? "<none>",
                    "jid": account.rawValue,
                    "push_module": registration.module,
                    "service": service,
                    "token": registration.node
                ]
            )
        }
        records[key] = Record(service: service, nodes: registrations.map(\.node))
        saveRecords()
        declared[key] = signature
    }

    private func performRemove(_ account: BareJID, api: TackyAPI) async {
        let key = Self.key(account)
        var targets: [Target] = []
        let current = [apnsToken, voIPToken].compactMap { $0 }
        if let record = records[key] {
            targets += record.nodes.map { Target(service: record.service, node: $0) }
            targets += current.map { Target(service: record.service, node: $0) }
        } else {
            for service in [AppPushConfiguration.fallbackServiceJID(account: account), AppPushConfiguration.legacyServiceJID] {
                targets += current.map { Target(service: service, node: $0) }
            }
        }
        var seen = Set<Target>()
        for target in targets where seen.insert(target).inserted {
            await api.pushRemoveTarget(account.rawValue, serviceJID: target.service, node: target.node)
        }
        records[key] = nil
        declared[key] = nil
        saveRecords()
        #if DEBUG
            AppPushDiagnosticsStore.clearRegistration(.regular)
            AppPushDiagnosticsStore.clearRegistration(.voIP)
        #endif
        logger.log("[push]", .trace, "push targets withdrawn", ["jid": account.rawValue, "count": String(seen.count)])
    }

    private func serially(_ work: @escaping @MainActor () async -> Void) async {
        let previous = chain
        let task = Task { @MainActor in
            await previous?.value
            await work()
        }
        chain = task
        await task.value
    }

    private static func signature(service: String, registrations: [AppPushConfiguration.Registration]) -> String {
        ([service] + registrations.map { reg in
            reg.node + "|" + reg.options.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ",")
        }).joined(separator: ";")
    }

    private static func key(_ account: BareJID) -> String {
        account.rawValue.lowercased()
    }

    private static func loadRecords(_ defaults: UserDefaults) -> [String: Record] {
        guard let data = defaults.data(forKey: recordsKey),
              let records = try? JSONDecoder().decode([String: Record].self, from: data)
        else { return [:] }
        return records
    }

    private func saveRecords() {
        guard let data = try? JSONEncoder().encode(records) else { return }
        defaults.set(data, forKey: Self.recordsKey)
    }
}
