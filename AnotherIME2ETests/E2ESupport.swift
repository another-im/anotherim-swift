import Foundation
import XCTest
@testable import AnotherIM

// The live server's harness: one libtacky runtime holding both test accounts,
// on a temporary directory of its own (never the app's store, keychain or
// settings), opened by the run's first test and closed after its last.

struct E2EError: Error, CustomStringConvertible {
    let description: String

    init(_ description: String) {
        self.description = description
    }
}

/// The two test accounts, from `credentials.json` beside this file (never committed).
struct E2ECredentials: Decodable, Sendable {
    struct Account: Decodable, Sendable {
        let jid: String
        let password: String
    }

    let first: Account
    let second: Account

    static let fileURL = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("credentials.json")

    /// Skips the test when the file is missing.
    static func load() throws -> E2ECredentials {
        guard let data = try? Data(contentsOf: fileURL) else {
            throw XCTSkip("no \(fileURL.path): the E2E tests need the two test accounts")
        }
        return try JSONDecoder().decode(E2ECredentials.self, from: data)
    }
}

/// Poll `probe` until it answers, or fail after `timeout`.
func eventually<T: Sendable>(
    _ what: String,
    timeout: Duration = E2ESession.timeout,
    every interval: Duration = .milliseconds(100),
    _ probe: @Sendable () async throws -> T?
) async throws -> T {
    let deadline = ContinuousClock.now + timeout
    while true {
        if let value = try await probe() { return value }
        guard ContinuousClock.now < deadline else { throw E2EError("\(what): not within \(timeout)") }
        try await Task.sleep(for: interval)
    }
}

/// Every runtime event since the session opened, in order, for waits that cannot miss one.
actor E2EEvents {
    private var log: [XMPPEvent] = []
    private var pump: Task<Void, Never>?

    var mark: Int {
        log.count
    }

    func follow(_ stream: AsyncStream<XMPPEvent>) {
        pump?.cancel()
        pump = Task { [weak self] in
            for await event in stream {
                await self?.append(event)
            }
        }
    }

    private func append(_ event: XMPPEvent) {
        log.append(event)
    }

    func all(since mark: Int) -> [XMPPEvent] {
        Array(log[min(mark, log.count)...])
    }

    func first<T: Sendable>(since mark: Int, _ match: @Sendable (XMPPEvent) -> T?) -> T? {
        for event in log[min(mark, log.count)...] {
            if let value = match(event) { return value }
        }
        return nil
    }
}

/// One runtime with both accounts signed in, on a directory deleted at the end.
actor E2ESession {
    static let timeout: Duration = .seconds(30)
    /// This device's OMEMO label, so the identities the runs leave can be told
    /// apart. They are not wiped: `omemo own_devices` and the wipe read
    /// testman001's whole OMEMO 2 bundles node in one reply, which is over the
    /// stream's 1 MiB limit and drops the connection.
    static let deviceLabel = "another.im E2E test"

    /// testman001 and testman052, lowercased.
    nonisolated let first: String
    nonisolated let second: String
    nonisolated let events = E2EEvents()

    private let credentials: E2ECredentials
    private let root: URL
    private let directories: TackyConfiguration.Directories
    private let clientForm: String
    private var runtime: XMPPRuntime

    var api: TackyAPI {
        get async { await runtime.api }
    }

    private init(credentials: E2ECredentials, root: URL, clientForm: String) {
        self.credentials = credentials
        self.root = root
        self.clientForm = clientForm
        first = credentials.first.jid.lowercased()
        second = credentials.second.jid.lowercased()
        directories = TackyConfiguration.Directories(
            config: root.appendingPathComponent("config", isDirectory: true),
            data: root.appendingPathComponent("data", isDirectory: true),
            cache: root.appendingPathComponent("cache", isDirectory: true)
        )
        runtime = Self.makeRuntime(directories, clientForm: clientForm)
    }

    private static func makeRuntime(_ directories: TackyConfiguration.Directories, clientForm: String) -> XMPPRuntime {
        let arguments = TackyConfiguration.arguments(directories: directories, clientForm: clientForm)
        return XMPPRuntime(logger: AppLogger(), transport: LibraryTransport(arguments: arguments))
    }

    /// The store every run reuses, both accounts signed in, their OMEMO identities ready and trusting each other.
    /// One store for good: a new one would publish one more OMEMO device on each account every run.
    static func open(_ credentials: E2ECredentials) async throws -> E2ESession {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let root = caches.appendingPathComponent("anotherim-e2e", isDirectory: true)
        let clientForm = await MainActor.run { TackyConfiguration.clientForm }
        let session = E2ESession(credentials: credentials, root: root, clientForm: clientForm)
        do {
            try await session.boot(signIn: true)
            try await session.prepareOmemo()
            return session
        } catch {
            await session.close()
            throw error
        }
    }

    private func boot(signIn: Bool) async throws {
        for url in [directories.config, directories.data, directories.cache] {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        let mark = await events.mark
        let api = await runtime.api
        await events.follow(await runtime.events())
        try await runtime.start()
        // The two are strangers to each other unless a test befriends them.
        await api.settingSet("messages_from_strangers", value: "1")
        let status = try await api.backend.request(TackyWire.Storage.status()).stringValue
        guard status == "plaintext" || status == "unlocked" else { throw E2EError("the E2E store is \(status)") }
        let known = Set(try await api.accountList())
        for account in [credentials.first, credentials.second] {
            if signIn, !known.contains(account.jid.lowercased()) {
                await api.accountAdd(account.jid.lowercased(), password: account.password)
                await api.omemoSetDeviceLabel(account.jid.lowercased(), label: Self.deviceLabel)
            }
            await api.accountEnable(account.jid.lowercased())
        }
        for account in [first, second] {
            let signedIn = try await waitFor("\(account) connected", since: mark, timeout: .seconds(90)) { event -> String? in
                guard event.account?.rawValue == account else { return nil }
                switch event.kind {
                case .connectionState(.ready): return ""
                case .authError(let message): return message.isEmpty ? "refused" : message
                default: return nil
                }
            }
            guard signedIn.isEmpty else { throw E2EError("\(account) could not sign in: \(signedIn)") }
        }
    }

    /// Each account's identity published and each trusting the other's device
    /// here, blindly: a blind trust stays on this device (omemo `trust`).
    private func prepareOmemo() async throws {
        let api = await api
        var devices: [String: Int] = [:]
        for account in [first, second] {
            devices[account] = try await eventually("\(account) has an OMEMO identity", timeout: .seconds(60), every: .milliseconds(500)) { () async -> Int? in
                let device = (try? await api.omemoDeviceID(account)) ?? 0
                return device == 0 ? nil : device
            }
        }
        for (account, peer) in [(first, second), (second, first)] {
            let device = devices[peer] ?? 0
            _ = try await eventually("\(account) trusts \(peer)'s device \(device)", timeout: .seconds(60), every: .seconds(1)) { () async -> JSONValue? in
                _ = try? await api.backend.request(TackyWire.Omemo.prepareChat(acc: account, jid: peer))
                let known = (try? await api.backend.call(TackyWire.Omemo.deviceList(acc: account, jid: peer))) ?? []
                guard known.contains(device) else { return nil }
                return try? await api.backend.request(TackyWire.Omemo.trust(acc: account, device: device, jid: peer, state: "trusted", blind: true))
            }
        }
    }

    /// Stop the runtime and start a new one on the same directory, as an app relaunch does.
    func restart() async throws {
        try await stop()
        runtime = Self.makeRuntime(directories, clientForm: clientForm)
        try await boot(signIn: false)
    }

    private func stop() async throws {
        let api = await api
        for account in [first, second] {
            await api.accountDisable(account)
        }
        let runtime = runtime
        let accounts = try [BareJID(first), BareJID(second)]
        _ = try? await eventually("both accounts disconnected", timeout: .seconds(10)) { () async -> Bool? in
            for account in accounts {
                guard await runtime.state(for: account) == .stopped else { return nil }
            }
            return true
        }
        await runtime.backend.stop()
        // tacky_destroy waits two seconds and leaves a slower one to finish on
        // its own; a backend created while the old thread still finalizes Tcl
        // can panic the process ("Tcl_WaitForEvent: Notifier not initialized").
        try await Task.sleep(for: .seconds(10))
    }

    /// The store stays for the next run (`open`).
    func close() async {
        try? await stop()
    }

    // MARK: - Waiting

    nonisolated func mark() async -> Int {
        await events.mark
    }

    /// The first event since `mark` that `match` takes.
    nonisolated func waitFor<T: Sendable>(
        _ what: String,
        since mark: Int,
        timeout: Duration = E2ESession.timeout,
        _ match: @escaping @Sendable (XMPPEvent) -> T?
    ) async throws -> T {
        let events = events
        return try await eventually(what, timeout: timeout) { await events.first(since: mark, match) }
    }

    /// The `message New` of `body` at `account` in `chat`.
    nonisolated func received(_ body: String, by account: String, in chat: String, since mark: Int) async throws -> TackyMessage {
        do {
            return try await waitFor("\(account) gets “\(body)” in \(chat)", since: mark) { event in
                guard event.account?.rawValue == account, case .messageNew(let jid, let message) = event.kind else { return nil }
                guard jid.lowercased() == chat.lowercased(), message.body == body else { return nil }
                return message
            }
        } catch {
            let seen = await events.all(since: mark).compactMap { event -> String? in
                guard ["message", "error", "omemo"].contains(event.raw.module) else { return nil }
                return "\(event.raw.module) \(event.raw.name) \(event.raw.args.serialized().prefix(400))"
            }
            throw E2EError("\(error); events since: \(seen.joined(separator: "\n"))")
        }
    }

    /// Our own row of `body` in `chat` once the server has it, under the key it settled on.
    func ownRow(_ body: String, account: String, chat: String) async throws -> TackyMessage {
        try await row(account: account, chat: chat, "\(account)'s “\(body)” sent") { row in
            // As the app reads it (Delivery): "" is sent.
            row.isOutgoing && row.body == body && !["pending", "uploading", "failed"].contains(row.serverStatus)
        }
    }

    /// The newest row of the chat's stored history that `match` takes.
    func row(account: String, chat: String, _ what: String, timeout: Duration = E2ESession.timeout, _ match: @escaping @Sendable (TackyMessage) -> Bool) async throws -> TackyMessage {
        let api = await api
        do {
            return try await eventually(what, timeout: timeout, every: .milliseconds(250)) {
                try await api.messageHistory(account, chat: chat, limit: 30, tag: "e2e").last(where: match)
            }
        } catch {
            let rows = try await api.messageHistory(account, chat: chat, limit: 3, tag: "e2e").map { row in
                "\(row.timestamp) “\(row.body)” out=\(row.isOutgoing) server=\(row.serverStatus) remote=\(row.remoteStatus) \(row.encryption)"
            }
            throw E2EError("\(error); the newest rows: \(rows.joined(separator: "; "))")
        }
    }
}

/// testman001's roster item for testman052 and testman052's for testman001, as a test found them.
struct E2ERosterSnapshot: Sendable {
    let mine: RosterItem?
    let theirs: RosterItem?
}

extension E2ESession {
    nonisolated func rosterSnapshot() async throws -> E2ERosterSnapshot {
        let api = await api
        return E2ERosterSnapshot(
            mine: try await api.rosterGet(first).first { $0.jid == second },
            theirs: try await api.rosterGet(second).first { $0.jid == first }
        )
    }

    /// Both items gone, which also ends the subscriptions both ways.
    nonisolated func forgetEachOther() async throws {
        let api = await api
        let (me, peer) = (first, second)
        await api.rosterRemove(me, jid: peer)
        await api.rosterRemove(peer, jid: me)
        let gone = try? await eventually("both rosters without the other", timeout: .seconds(10)) { () async throws -> Bool? in
            let one = try await api.rosterGet(me).contains { $0.jid == peer }
            let two = try await api.rosterGet(peer).contains { $0.jid == me }
            return one || two ? nil : true
        }
        guard gone == nil else { return }
        let stored = try await rosterSnapshot()
        for account in [me, peer] {
            _ = try await api.backend.request(TackyWire.Roster.request(acc: account))
        }
        let fetched = try await rosterSnapshot()
        print("e2e: roster remove left items: stored \(String(describing: stored.mine)), \(String(describing: stored.theirs)); fetched again \(String(describing: fetched.mine)), \(String(describing: fetched.theirs))")
        await api.rosterRemove(me, jid: peer)
        await api.rosterRemove(peer, jid: me)
        _ = try await eventually("both rosters without the other, removed again") { () async throws -> Bool? in
            let one = try await api.rosterGet(me).contains { $0.jid == peer }
            let two = try await api.rosterGet(peer).contains { $0.jid == me }
            return one || two ? nil : true
        }
    }

    /// testman052 asks testman001, who approves and asks back, and testman052
    /// approves: both at subscription `both`, from nothing.
    nonisolated func befriend() async throws {
        let api = await api
        let (me, peer) = (first, second)
        let snapshot = try await rosterSnapshot()
        if snapshot.mine?.subscription == "both", snapshot.theirs?.subscription == "both" { return }
        if snapshot.mine != nil || snapshot.theirs != nil {
            try await forgetEachOther()
        }
        let mark = await mark()
        await api.rosterAdd(peer, jid: me)
        try await subscribeRequest(to: me, from: peer, since: mark)
        await api.rosterApprove(me, jid: peer)
        await api.rosterAdd(me, jid: peer)
        try await subscribeRequest(to: peer, from: me, since: mark)
        await api.rosterApprove(peer, jid: me)
        _ = try await eventually("both rosters at subscription both") { () async throws -> Bool? in
            let one = try await api.rosterGet(me).first { $0.jid == peer }
            let two = try await api.rosterGet(peer).first { $0.jid == me }
            return one?.subscription == "both" && two?.subscription == "both" ? true : nil
        }
    }

    private nonisolated func subscribeRequest(to account: String, from jid: String, since mark: Int) async throws {
        _ = try await waitFor("\(account) is asked by \(jid)", since: mark) { event -> Bool? in
            guard event.account?.rawValue == account, case .rosterSubscribe(let from, "subscribe", _, _, _) = event.kind, from == jid else { return nil }
            return true
        }
    }

    /// The items as the snapshot had them: none, or their name and groups
    /// (a subscription short of `both` cannot be put back, and throws).
    nonisolated func restoreRoster(_ snapshot: E2ERosterSnapshot) async throws {
        if snapshot.mine == nil, snapshot.theirs == nil {
            try await forgetEachOther()
            return
        }
        let api = await api
        for (account, item) in [(first, snapshot.mine), (second, snapshot.theirs)] {
            guard let item else { continue }
            await api.backend.notify(TackyWire.Roster.item(acc: account, jid: item.jid, groups: item.groups, name: item.name))
            guard item.subscription == "both" else {
                throw E2EError("\(account)'s item for \(item.jid) was at \(item.subscription) before the test and is at both now")
            }
        }
    }
}

/// The base of every E2E class: the run's one session, opened by the first test.
class E2ETestCase: XCTestCase {
    /// The session; skips the test without credentials.json.
    func session() async throws -> E2ESession {
        try await E2ESessions.shared.session(credentials: try E2ECredentials.load())
    }

    /// A body no earlier run sent.
    func uniqueBody(_ what: String) -> String {
        "e2e \(what) \(UUID().uuidString.prefix(8))"
    }
}

/// The run's session. One for every class, not one each: a process that
/// creates and destroys libtacky a few times panics in Tcl ("Tcl_WaitForEvent:
/// Notifier not initialized"), and each fresh store publishes one more OMEMO
/// identity per account that nothing can wipe (see `E2ESession.deviceLabel`).
actor E2ESessions {
    static let shared = E2ESessions()

    private var opening: Task<E2ESession, any Error>?

    func session(credentials: E2ECredentials) async throws -> E2ESession {
        if let opening { return try await opening.value }
        let task = Task { try await E2ESession.open(credentials) }
        opening = task
        await MainActor.run { XCTestObservationCenter.shared.addTestObserver(E2EBundleObserver()) }
        return try await task.value
    }

    func close() async {
        guard let task = opening, let session = try? await task.value else { return }
        opening = nil
        await session.close()
    }
}

/// Closes the session once every class has run.
@MainActor
private final class E2EBundleObserver: NSObject, @preconcurrency XCTestObservation {
    func testBundleDidFinish(_: Bundle) {
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            await E2ESessions.shared.close()
            done.signal()
        }
        _ = done.wait(timeout: .now() + 60)
    }
}
