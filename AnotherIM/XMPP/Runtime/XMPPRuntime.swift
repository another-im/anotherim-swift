import Foundation

/// The app's handle on the backend: the process-wide lifecycle, the
/// connection state of every account, the typed API and the event stream
/// the screens subscribe to (TACKY-MIGRATION.md §3, Phase 2).
///
/// There is one backend for every account (Tacky's `taco`), where the FFI
/// crate had a client per account; the account is an argument (`acc`) of
/// every frame, never a handle. So this actor keeps per-account state only
/// where the backend reports it (`conn State`) or keeps nothing to ask
/// (`roster Subscribe`); everything else is a request through `api`.
actor XMPPRuntime {
    let backend: TackyBackend
    let api: TackyAPI
    let logger: AppLogger

    private var states: [BareJID: XMPPConnectionState] = [:]
    private var lastConnectionErrors: [BareJID: XMPPError] = [:]
    private var subscriptionRequests: [BareJID: [BareJID: String]] = [:]
    /// The line each open request carried (RFC 6121 <status/>), when it had one.
    private var subscriptionRequestLines: [BareJID: [BareJID: String]] = [:]
    /// The catch-ups running, by account: "" for the account's archive
    /// walk, a chat's JID for its own (a room's, a gateway contact's fill),
    /// from `message <CatchupStarted>` to its `<CatchupDone>`. A chat
    /// opened mid-run never heard the start (ChatViewModel.learnCatchup).
    private var catchups: [BareJID: Set<String>] = [:]
    private var subscribers: [UUID: Subscriber] = [:]
    private var pumpTask: Task<Void, Never>?
    private var started = false
    private var starting: Task<Void, any Error>?

    /// `transport` is the linked library in the app and a `FakeTransport` in tests.
    init(logger: AppLogger, transport: any TackyTransport) {
        self.logger = logger
        backend = TackyBackend(transport: transport, logger: logger)
        api = TackyAPI(backend: backend)
    }

    var isStarted: Bool {
        started
    }

    /// Once, whoever asks: the flag is set before the first await, and a
    /// second caller while the first is still starting waits for that start
    /// (two pumps would hand every event to the subscribers twice).
    func start() async throws {
        if let starting {
            return try await starting.value
        }
        guard !started else { return }
        started = true
        let starting = Task {
            try await backend.start()
            let events = await backend.events()
            pump(events)
        }
        self.starting = starting
        defer { self.starting = nil }
        do {
            try await starting.value
        } catch {
            started = false
            throw error
        }
    }

    private func pump(_ events: AsyncStream<TackyEvent>) {
        pumpTask = Task { [weak self] in
            for await event in events {
                guard let self else { return }
                await self.consume(event)
            }
        }
    }

    /// Whether the backend is up and answering: false after `backend Dead`.
    var isBackendRunning: Bool {
        get async { await backend.isRunning }
    }

    /// A fresh backend under the same subscribers, for Retry after `backend
    /// Dead` (review 2026-09-29, L13): `start` did nothing once started, so
    /// Retry asked the dead backend again and failed the same way. The
    /// screens' event streams (this actor's) stay open; the backend's own is
    /// replaced, and the per-account state goes with the old backend.
    func restartBackend() async throws {
        guard started else {
            try await start()
            return
        }
        pumpTask?.cancel()
        pumpTask = nil
        await backend.stop()
        states.removeAll()
        lastConnectionErrors.removeAll()
        subscriptionRequests.removeAll()
        subscriptionRequestLines.removeAll()
        catchups.removeAll()
        api.sync.reset()
        try await backend.start()
        pump(await backend.events())
    }

    func stop() async {
        guard started else { return }
        started = false
        await backend.stop()
        pumpTask?.cancel()
        pumpTask = nil
        states.removeAll()
        subscriptionRequests.removeAll()
        subscriptionRequestLines.removeAll()
        catchups.removeAll()
        for subscriber in subscribers.values {
            subscriber.continuation.finish()
        }
        subscribers.removeAll()
    }

    // MARK: - Events

    /// A stream and what it asked for.
    private struct Subscriber {
        let continuation: AsyncStream<XMPPEvent>.Continuation
        let wants: @Sendable (XMPPEvent) -> Bool
    }

    /// Every backend event from now on, folded into `XMPPEvent`, in order;
    /// with `wants`, only the ones it accepts. The test runs here, on the
    /// runtime, before the event is queued: a screen on the main actor that
    /// handles a few kinds is not woken for every other one, and its queue
    /// does not fill with them while the main actor is busy (a catch-up is
    /// thousands of `message` events, most of them for other chats).
    func events(where wants: @escaping @Sendable (XMPPEvent) -> Bool = { _ in true }) -> AsyncStream<XMPPEvent> {
        let id = UUID()
        let (stream, continuation) = AsyncStream<XMPPEvent>.makeStream(bufferingPolicy: .unbounded)
        subscribers[id] = Subscriber(continuation: continuation, wants: wants)
        continuation.onTermination = { [weak self] _ in
            Task { await self?.removeSubscriber(id) }
        }
        return stream
    }

    private func removeSubscriber(_ id: UUID) {
        subscribers.removeValue(forKey: id)
    }

    /// A pre-approved subscribe (`preauth`) asks nothing; `unsubscribe` and
    /// `unsubscribed` close the question, as the screens always had it.
    private func noteSubscription(account: BareJID, jidText: String, type: String, nick: String, status: String, preauth: Bool) {
        guard let jid = try? BareJID(jidText), jid != account else { return }
        switch type {
        case "subscribe" where !preauth:
            subscriptionRequests[account, default: [:]][jid] = nick.trimmingCharacters(in: .whitespacesAndNewlines)
            subscriptionRequestLines[account, default: [:]][jid] = Self.requestLine(status)
            publishOpenRequests(of: account)

        case "unsubscribe", "unsubscribed":
            forgetSubscriptionRequest(jid, account: account)

        default:
            break
        }
    }

    private func consume(_ raw: TackyEvent) {
        var event = XMPPEvent(raw)
        // The sync store's copy first (XMPPRuntime+Sync.swift): a row told
        // now carries the draft the store holds, and the drafts, pins and
        // folders kept there are told after the frame that changed them.
        let derived = takeSync(&event)
        if let account = event.account {
            switch event.kind {
            case .connectionState(let state):
                states[account] = state
                if case .ready = state {
                    lastConnectionErrors.removeValue(forKey: account)
                }

            case .authError(let failure):
                lastConnectionErrors[account] = failure.error

            case .connError(let message), .disconnected(let message):
                lastConnectionErrors[account] = XMPPError(.connectionFailed, message.isEmpty ? "Connection failed." : message)

            case .rosterSubscribe(let jidText, let type, let nick, let status, let preauth):
                noteSubscription(account: account, jidText: jidText, type: type, nick: nick, status: status, preauth: preauth)

            case .accountRemoved, .accountDisabled:
                states.removeValue(forKey: account)
                lastConnectionErrors.removeValue(forKey: account)
                subscriptionRequests.removeValue(forKey: account)
                subscriptionRequestLines.removeValue(forKey: account)

            default:
                break
            }
        }
        // Kept across a lock: the unlock only reconnects, and the backend
        // keeps quiet about a request it said less than 60 s before.
        if case .storageDestroyed = event.kind {
            subscriptionRequests.removeAll()
            subscriptionRequestLines.removeAll()
        }
        trackCatchups(event)
        publish(event)
        for extra in derived {
            publish(extra)
        }
    }

    // MARK: - Connection state

    /// The last `conn State` of an account; `.failed` with the last error when
    /// the session reported one and no state since; `.stopped` when unknown.
    func state(for account: BareJID) -> XMPPConnectionState {
        if let state = states[account] {
            if case .stopped = state, let error = lastConnectionErrors[account] {
                return .failed(error)
            }
            return state
        }
        if let error = lastConnectionErrors[account] {
            return .failed(error)
        }
        return .stopped
    }

    func lastConnectionError(for account: BareJID) -> XMPPError? {
        lastConnectionErrors[account]
    }

    /// The accounts the session has reported a state for.
    func activeAccounts() -> [BareJID] {
        states.keys.sorted()
    }

    /// Have the accounts that are ready now say so again.
    func repeatReady(_ accounts: [BareJID]) async {
        for account in accounts where states[account] == .ready {
            await api.connPull(account.rawValue, event: "State")
        }
    }

    // MARK: - Accounts

    /// Every configured account, with what `account get` says about it.
    func accounts() async throws -> [AccountRecord] {
        let jids = try await api.accountList()
        var out: [AccountRecord] = []
        for jid in jids {
            if let record = AccountRecord(try await api.accountGet(jid)) {
                out.append(record)
            }
        }
        return out.sorted { $0.bareJID < $1.bareJID }
    }

    func account(_ jid: BareJID) async throws -> AccountRecord? {
        guard try await api.accountExists(jid.rawValue) else { return nil }
        return AccountRecord(try await api.accountGet(jid.rawValue))
    }

    func containsAccount(_ jid: BareJID) async throws -> Bool {
        try await api.accountExists(jid.rawValue)
    }

    /// Store and enable an account. A bad password is reported as
    /// `conn AuthError` later; `login` is the version that waits for it.
    func addAccount(_ jid: BareJID, password: String, websocketURL: String? = nil) async {
        await addAccount(jid, password: password, endpoint: AccountEndpoint(websocketURL: websocketURL ?? ""))
    }

    func setAccountEnabled(_ enabled: Bool, for jid: BareJID) async {
        if enabled {
            await api.accountEnable(jid.rawValue)
        } else {
            await api.accountDisable(jid.rawValue)
            states.removeValue(forKey: jid)
        }
    }

    /// Forget the account and its local cache (history, keys). The server
    /// keeps the account; `api.accountUnregister` deletes it there first.
    func removeAccount(_ jid: BareJID) async {
        await api.accountRemove(jid.rawValue)
        states.removeValue(forKey: jid)
        lastConnectionErrors.removeValue(forKey: jid)
    }

    /// Add and enable an account and wait for the first verdict: `ready`, or
    /// `conn AuthError` / `ConnError` / `Disconnected`. On failure the
    /// account is removed again (the FFI crate's throwaway login client, as
    /// `account add` + `enable` + a wait; TACKY-MIGRATION.md §3, Phase 2).
    /// An account that already exists is refused before anything is sent.
    func login(_ jid: BareJID, password: String, websocketURL: String? = nil, timeout: Duration = .seconds(45)) async throws {
        try await login(jid, password: password, endpoint: AccountEndpoint(websocketURL: websocketURL ?? ""), timeout: timeout)
    }

    /// Sign in with the token an `xmpp:…?login` URI carries (the other side
    /// of `account link_device`); answers the bare JID once connected.
    ///
    /// A link for an account this install already has is refused before
    /// anything is sent, as `login` refuses one (review 2026-09-29, M2):
    /// `account add_from_uri` writes the link's token over the existing row,
    /// and a sign-in that then failed or timed out -- the account disabled,
    /// a bad network -- removed the account, history and keys and all. A
    /// link whose account cannot be read here is checked against the list
    /// instead, and only an account this call created is removed again.
    func loginFromUri(_ uri: String, timeout: Duration = .seconds(45)) async throws -> BareJID {
        if let named = Self.accountInLoginUri(uri), try await api.accountExists(named.rawValue) {
            throw XMPPError.alreadyExists(named.rawValue)
        }
        let before = Set(try await api.accountList().map { $0.lowercased() })
        let stream = events()
        let jid = try await holdingFolders(of: Self.accountInLoginUri(uri), known: before) {
            try BareJID(try await api.accountAddFromUri(uri))
        }
        let created = !before.contains(jid.rawValue.lowercased())
        await api.accountEnable(jid.rawValue)
        do {
            try await waitForConnection(jid, stream: stream, timeout: timeout)
        } catch {
            if created {
                await removeAccount(jid)
            }
            throw error
        }
        return jid
    }

    /// The account an `xmpp:…?login` link names (account.tcl's `LoginUri
    /// parse`, the address part only), or nil when it names none this can
    /// read.
    static func accountInLoginUri(_ uri: String) -> BareJID? {
        var rest = uri.trimmingCharacters(in: .whitespacesAndNewlines)
        if let hash = rest.firstIndex(of: "#") {
            rest = String(rest[..<hash])
        }
        guard rest.lowercased().hasPrefix("xmpp:") else { return nil }
        rest = String(rest.dropFirst(5))
        if rest.hasPrefix("//") {
            let path = rest.dropFirst(2)
            guard let slash = path.firstIndex(of: "/") else { return nil }
            rest = String(path[path.index(after: slash)...])
        }
        let address = rest.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
        guard let decoded = address.removingPercentEncoding else { return nil }
        let bare = decoded.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
        return try? BareJID(bare.lowercased())
    }

    /// Wait until the account is `ready`, or throw the error the session
    /// reported. `stream` must have been opened before the trigger was sent.
    func waitForConnection(_ jid: BareJID, stream: AsyncStream<XMPPEvent>? = nil, timeout: Duration = .seconds(45)) async throws {
        if case .ready = state(for: jid) { return }
        let events = stream ?? self.events()
        let waiter = Task { () throws in
            for await event in events {
                guard event.account == jid else { continue }
                // `account add` and `enable` are notifies: a refusal comes
                // back as `error <MethodError>` for the account, and waiting
                // out the whole timeout for it helped nobody (review
                // 2026-09-29, L13).
                if case .backendError(let message) = event.kind, event.raw.args["module"].stringValue == "account" {
                    throw XMPPError(.invalidArgument, message)
                }
                switch event.kind {
                case .connectionState(.ready):
                    return

                case .authError(let failure):
                    throw failure.error

                case .connError(let message), .disconnected(let message):
                    throw XMPPError(.connectionFailed, message.isEmpty ? "Connection failed." : message)

                case .connectionState(.failed(let error)):
                    throw error

                default:
                    continue
                }
            }
            // A cancelled task's `for await` ends with nil rather than
            // throwing, so the timeout is told apart from a stopped backend here.
            try Task.checkCancellation()
            throw XMPPError.notRunning
        }
        let timer = Task {
            try await Task.sleep(for: timeout)
            waiter.cancel()
        }
        defer { timer.cancel() }
        do {
            try await waiter.value
        } catch is CancellationError {
            throw XMPPError.timeout("Connecting to \(jid.domain)")
        }
    }

    // MARK: - Application lifecycle (porting guide §O)

    /// XEP-0352: tell every session whether the app is on screen.
    func setApplicationActive(_ active: Bool) async {
        await api.connSetActive(active)
    }

    /// Going to the background: drop the sockets without a footer so the
    /// server keeps the sessions and pushes; a live call's account stays.
    func suspendAccounts(excluding activeAccount: BareJID? = nil) async {
        if let activeAccount {
            for account in states.keys where account != activeAccount {
                await api.connSuspend(account.rawValue)
            }
        } else {
            await api.connSuspend(nil)
        }
    }

    func resumeAccounts() async {
        await api.connResume(nil)
    }

    /// A path change: a waiting reconnect dials now, a live one is probed.
    func networkChanged() async {
        await api.connNetworkChanged(nil)
    }
}

// MARK: - Subscription requests
extension XMPPRuntime {
    /// The open requests to see an account's presence, contact -> the nick
    /// they gave. The backend keeps no list of them and says each once per
    /// login, right after the unlock and before a screen may listen (BUG_84:
    /// the contacts screen subscribed when its tab was first opened), so they
    /// are kept here, filled in `consume` before any subscriber hears the event.
    func subscriptionRequests(for account: BareJID) -> [BareJID: String] {
        subscriptionRequests[account] ?? [:]
    }

    /// A request answered: here (`roster approve` or `roster deny`), or
    /// elsewhere, as a roster item now `from` or `both` says.
    func forgetSubscriptionRequest(_ jid: BareJID, account: BareJID) {
        guard subscriptionRequests[account]?.removeValue(forKey: jid) != nil else { return }
        subscriptionRequestLines[account]?.removeValue(forKey: jid)
        publishOpenRequests(of: account)
    }

    private func publishOpenRequests(of account: BareJID) {
        let raw = TackyEvent(module: "roster", name: "OpenRequests", args: .object(["acc": .string(account.rawValue)]))
        publish(XMPPEvent(account: account, kind: .openRequests(Set(subscriptionRequests(for: account).keys)), raw: raw))
    }

    /// A request's line as it is kept: a stranger wrote it, so it is one
    /// line of at most 200 characters.
    static func requestLine(_ status: String) -> String {
        String(status.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(200))
    }

    /// The line an open request carried, "" when it had none or none is open.
    func subscriptionRequestLine(_ jid: BareJID, account: BareJID) -> String {
        subscriptionRequestLines[account]?[jid] ?? ""
    }
}

// MARK: - Signing in

/// The sign-in's ways that go beyond a JID and a password (`SignInModel`):
/// the connection named by hand, and the provider's own page (OAuth, the
/// backend's `oauth_begin` and `oauth_finish`), waited for as `login` waits.
extension XMPPRuntime {
    /// Store and enable an account by the connection named by hand (the
    /// sign-in's provider screen): what is left empty, the backend finds
    /// from the domain.
    func addAccount(_ jid: BareJID, password: String, endpoint: AccountEndpoint) async {
        try? await api.holdFolders(jid.rawValue)
        await api.accountAdd(
            jid.rawValue,
            password: password,
            host: endpoint.host.isEmpty ? nil : endpoint.host,
            port: endpoint.port,
            tls: endpoint.directTLS ? "direct" : nil,
            websocketURL: endpoint.websocketURL.isEmpty ? nil : endpoint.websocketURL
        )
        await api.accountEnable(jid.rawValue)
    }

    /// Add and enable the account by `endpoint` and wait for the first
    /// verdict, as `login` does.
    func login(_ jid: BareJID, password: String, endpoint: AccountEndpoint, timeout: Duration = .seconds(45)) async throws {
        if try await api.accountExists(jid.rawValue) {
            throw XMPPError.alreadyExists(jid.rawValue)
        }
        let stream = events()
        await addAccount(jid, password: password, endpoint: endpoint)
        do {
            try await waitForConnection(jid, stream: stream, timeout: timeout)
        } catch {
            await removeAccount(jid)
            throw error
        }
    }

    /// The provider's sign-in page for `jid` (`account oauth_begin`), to open
    /// in the browser; it comes back to `redirect`. An account that already
    /// exists is refused first, as `login` refuses one.
    func oauthBegin(_ jid: BareJID, redirect: String) async throws -> URL {
        if try await api.accountExists(jid.rawValue) {
            throw XMPPError.alreadyExists(jid.rawValue)
        }
        let begun = try await api.accountOAuthBegin(jid.rawValue, redirect: redirect)
        guard let url = URL(string: begun.url) else {
            throw XMPPError(.backend, "oauth_begin answered no url")
        }
        return url
    }

    /// The page came back to `callback`: `account oauth_finish` adds and
    /// enables the account, and this waits for its first verdict as `login`
    /// does, removing the account again on a failure.
    func loginWithOAuth(_ jid: BareJID, callback: URL, timeout: Duration = .seconds(45)) async throws -> BareJID {
        let stream = events()
        let added = try await holdingFolders(of: jid) {
            try BareJID(try await api.accountOAuthFinish(jid.rawValue, url: callback.absoluteString))
        }
        do {
            try await waitForConnection(added, stream: stream, timeout: timeout)
        } catch {
            await removeAccount(added)
            throw error
        }
        return added
    }

    /// `add` with the folders held from the account it is to add, and from the one it did.
    private func holdingFolders(of named: BareJID?, known: Set<String> = [], _ add: () async throws -> BareJID) async throws -> BareJID {
        if let named { try? await api.holdFolders(named.rawValue) }
        do {
            let added = try await add()
            if added != named {
                if let named { await api.setFoldersApart(named.rawValue, nil) }
                if !known.contains(added.rawValue.lowercased()) { try? await api.holdFolders(added.rawValue) }
            }
            return added
        } catch {
            if let named { await api.setFoldersApart(named.rawValue, nil) }
            throw error
        }
    }
}

/// A connection named by hand, as anotherim-js's provider screen has it
/// (`views/signin-card.ts`): a host and port to dial in place of the
/// domain's SRV records, STARTTLS or direct TLS, and a WebSocket URL that
/// outranks them. Empty, the backend finds the server from its name.
struct AccountEndpoint: Equatable, Sendable {
    var host = ""
    var port: Int?
    var directTLS = false
    var websocketURL = ""
}

// MARK: - Catch-ups
extension XMPPRuntime {
    /// Connected, with no catch-up of the account's or of a chat's running.
    func isSettled(_ account: BareJID) -> Bool {
        states[account] == .ready && catchups[account]?.isEmpty != false
    }

    /// Whether a catch-up covers the chat now: the account's archive walk,
    /// or the chat's own.
    func isCatchingUp(_ account: BareJID, chat: String) -> Bool {
        guard let running = catchups[account] else { return false }
        return running.contains { $0.isEmpty || RoomAddress.sameChat($0, chat) }
    }

    /// `catchups` kept from the brackets. A catch-up cut off by a drop, or
    /// by the backend's end, never closes (ChatViewModel.connectionChanged).
    private func trackCatchups(_ event: XMPPEvent) {
        if case .backendDead = event.kind {
            catchups.removeAll()
            return
        }
        guard let account = event.account else { return }
        switch event.kind {
        case .messageCatchupStarted(let jid):
            catchups[account, default: []].insert(jid)

        case .messageCatchupDone(let jid, _):
            catchups[account]?.remove(jid)

        case .connectionState(let state) where !state.permitsOnlineActions:
            catchups.removeValue(forKey: account)

        case .accountRemoved, .accountDisabled:
            catchups.removeValue(forKey: account)

        default:
            break
        }
    }
}

extension XMPPRuntime {
    /// The library, started with the app's profile directories.
    static func library(logger: AppLogger, clientForm: String) throws -> XMPPRuntime {
        let directories = try TackyConfiguration.directories()
        let arguments = TackyConfiguration.arguments(directories: directories, clientForm: clientForm)
        logger.log("[tacky]", .info, "library", [
            "abi": String(LibraryTransport.headerABIVersion),
            "protocols": String(LibraryTransport.builtProtocols, radix: 16)
        ])
        return XMPPRuntime(logger: logger, transport: LibraryTransport(arguments: arguments))
    }

    /// One event to every subscriber that wants it (`consume`, and what the
    /// sync store's read tells, XMPPRuntime+Sync.swift).
    func publish(_ event: XMPPEvent) {
        for subscriber in subscribers.values where subscriber.wants(event) {
            subscriber.continuation.yield(event)
        }
    }
}
