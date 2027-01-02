import Foundation

/// One event from the backend: `["event", module, "Name", {args}]`.
///
/// `name` is bare: the backend spells a few events with angle brackets
/// (`"<OwnRead>"`, `"<Notify>"`, `"<PreferredCamera>"`) and the rest
/// without, and the app never wants to know which (porting guide, "What the
/// Qt client does"). `acc` is the account the event is for, when it names one.
struct TackyEvent: Equatable, Sendable {
    let module: String
    let name: String
    let args: JSONValue

    init(module: String, name: String, args: JSONValue) {
        self.module = module
        self.name = name.trimmingCharacters(in: CharacterSet(charactersIn: "<>"))
        self.args = args
    }

    var acc: String? {
        let value = args["acc"].stringValue
        return value.isEmpty ? nil : value
    }

    /// The `jid` argument, which is the chat on `message` and `chatlist` events.
    var jid: String {
        args["jid"].stringValue
    }

    func matches(_ module: String, _ name: String) -> Bool {
        self.module == module && self.name == name
    }
}

/// What a request fails with.
enum TackyError: Error, Equatable, LocalizedError, Sendable {
    /// `["error", token, message]`: the backend's own words, shown as they are.
    case backend(String)
    /// The backend emitted `backend Dead` and answers nothing any more.
    case dead(String)
    /// `start()` has not been called, or `stop()` has.
    case notRunning
    /// No reply inside the timeout: a backend bug (README.md §4.5), never a
    /// user-facing condition, so the text names the frame.
    case timeout(module: String, method: String)
    /// A reply that is not the shape the caller expected.
    case badReply(String)

    var errorDescription: String? {
        switch self {
        case .backend where isMainTierClosed:
            return String(localized: "Error.duringCall", defaultValue: "Not available until the call ends")

        case .backend(let message): return message
        case .dead(let error): return "The backend stopped: \(error)"
        case .notRunning: return "The backend is not running."
        case .timeout(let module, let method): return "No reply from the backend to \(module) \(method)."
        case .badReply(let what): return "Unexpected reply from the backend: \(what)."
        }
    }

    /// `TACKY TIER call`: the account has no chats while a call holds it in the call tier. the wire brings the words alone
    var isMainTierClosed: Bool {
        backendMessage?.contains("the main tier is closed") == true
    }

    /// The backend's own message, for a screen that shows it; `nil` for the
    /// app-side faults.
    var backendMessage: String? {
        if case .backend(let message) = self { return message }
        return nil
    }
}

/// The app's end of the JSON protocol: requests get a token and wait for the
/// reply that carries it, notifies go out and are forgotten, events fan out
/// to every subscriber (TACKY-MIGRATION.md §3, Phase 1).
///
/// One frame at a time, in the order the backend emitted them: the transport
/// yields every frame into one stream and this actor consumes it, so a
/// `message New` is always handled before the `message Status` that follows
/// it. Subscribers get the same order.
actor TackyBackend {
    /// How long a request waits before it is declared unanswered.
    static let defaultTimeout: Duration = .seconds(120)

    private let transport: any TackyTransport
    private let logger: AppLogger
    private var running = false
    private var deadReason: String?
    private var nextToken = 1
    private var pending: [Int: PendingRequest] = [:]
    /// The token of the last request sent under each sharing key (`request(sharedAs:)`).
    private var sharedTokens: [String: Int] = [:]
    private var subscribers: [UUID: AsyncStream<TackyEvent>.Continuation] = [:]
    private var pumpTask: Task<Void, Never>?
    private var pumpContinuation: AsyncStream<String>.Continuation?

    /// A request out, and everyone waiting for its reply: its sender, and
    /// whoever asked the same meanwhile (`request(sharedAs:)`).
    private struct PendingRequest {
        let module: String
        let method: String
        var waiters: [UUID: CheckedContinuation<JSONValue, any Error>]
        let timeoutTask: Task<Void, Never>
        let sharedKey: String?
    }

    init(transport: any TackyTransport, logger: AppLogger) {
        self.transport = transport
        self.logger = logger
    }

    var isRunning: Bool {
        running && deadReason == nil
    }

    /// Bring the backend up. Frames may arrive before this returns; they are
    /// queued and handled in order.
    func start() throws {
        guard !running else { return }
        let (stream, continuation) = AsyncStream<String>.makeStream(bufferingPolicy: .unbounded)
        pumpContinuation = continuation
        try transport.start { frame in
            continuation.yield(frame)
        }
        running = true
        deadReason = nil
        pumpTask = Task { [weak self] in
            for await frame in stream {
                guard let self else { return }
                await self.receive(frame)
            }
        }
    }

    /// Tear the backend down: every pending request fails, every subscriber's
    /// stream ends.
    func stop() {
        guard running else { return }
        running = false
        transport.stop()
        pumpContinuation?.finish()
        pumpContinuation = nil
        pumpTask?.cancel()
        pumpTask = nil
        failAllPending(with: .notRunning)
        for continuation in subscribers.values {
            continuation.finish()
        }
        subscribers.removeAll()
    }

    // MARK: Sending

    /// `["module","method",{args},token]`: one reply, or an error.
    ///
    /// With `sharedAs`, a request asked again under the same key while its
    /// reply has not been read is not sent again: the second caller waits
    /// for the first one's reply (web's `api.ts` `chatList`, whose read was
    /// sent up to seven times per account on a connect). Sharing is exact:
    /// frames are read here in the backend's order, so a reply not read yet
    /// is computed after every event already read -- the one that moved
    /// the second caller to ask included. One caller giving up (its task
    /// cancelled) leaves the request out for the others.
    func request(
        _ module: String,
        _ method: String,
        _ args: TackyArgs = [:],
        timeout: Duration = TackyBackend.defaultTimeout,
        sharedAs key: String? = nil
    ) async throws -> JSONValue {
        try await exchange(module, method, args, timeout: timeout, sharedAs: key).reply
    }

    /// `request`, with the token the reply came under: two callers holding
    /// the same token were handed the same reply (a shared one).
    func exchange(
        _ module: String,
        _ method: String,
        _ args: TackyArgs = [:],
        timeout: Duration = TackyBackend.defaultTimeout,
        sharedAs key: String? = nil
    ) async throws -> (token: Int, reply: JSONValue) {
        guard running else { throw TackyError.notRunning }
        if let deadReason { throw TackyError.dead(deadReason) }
        let waiter = UUID()
        if let key, let token = sharedTokens[key], pending[token] != nil {
            let reply: JSONValue = try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<JSONValue, any Error>) in
                    guard pending[token] != nil else {
                        // Answered in between: never the case on one actor, but never a hang either.
                        continuation.resume(throwing: TackyError.badReply("\(module) \(method) answered while joined"))
                        return
                    }
                    pending[token]?.waiters[waiter] = continuation
                }
            } onCancel: {
                Task { await self.cancel(token, waiter: waiter) }
            }
            return (token, reply)
        }
        let token = nextToken
        nextToken += 1
        let frame = JSONValue.array([.string(module), .string(method), .object(args), .number(Double(token))]).serialized()
        logRequest("request", module, method, token: token)
        let reply: JSONValue = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<JSONValue, any Error>) in
                let timeoutTask = Task { [weak self] in
                    try? await Task.sleep(for: timeout)
                    guard !Task.isCancelled else { return }
                    await self?.timeOut(token)
                }
                pending[token] = PendingRequest(
                    module: module,
                    method: method,
                    waiters: [waiter: continuation],
                    timeoutTask: timeoutTask,
                    sharedKey: key
                )
                if let key {
                    sharedTokens[key] = token
                }
                transport.send(frame)
            }
        } onCancel: {
            Task { await self.cancel(token, waiter: waiter) }
        }
        return (token, reply)
    }

    /// `["module","method",{args}]`: no reply ever comes.
    func notify(_ module: String, _ method: String, _ args: TackyArgs = [:]) {
        guard running, deadReason == nil else { return }
        let frame = JSONValue.array([.string(module), .string(method), .object(args)]).serialized()
        logRequest("notify", module, method, token: nil)
        transport.send(frame)
    }

    /// A frame going out, as the log has it: its module, method and token, never what it carries
    private func logRequest(_ kind: String, _ module: String, _ method: String, token: Int?) {
        guard logger.isEnabled(.trace) else { return }
        logger.log("[tacky]", .trace, kind, ["method": "\(module).\(method)", "token": token.map(String.init) ?? "-"])
    }

    // MARK: Events

    /// Every event from now on, in order. Ends when the backend stops.
    func events() -> AsyncStream<TackyEvent> {
        let id = UUID()
        let (stream, continuation) = AsyncStream<TackyEvent>.makeStream(bufferingPolicy: .unbounded)
        subscribers[id] = continuation
        continuation.onTermination = { [weak self] _ in
            Task { await self?.removeSubscriber(id) }
        }
        if !running {
            continuation.finish()
        }
        return stream
    }

    private func removeSubscriber(_ id: UUID) {
        subscribers.removeValue(forKey: id)
    }

    // MARK: Receiving

    private func receive(_ text: String) {
        let frame: JSONValue
        do {
            frame = try JSONValue.parse(text)
        } catch {
            logger.log("[tacky]", .error, "unparsable frame", ["bytes": String(text.utf8.count)])
            return
        }
        guard let parts = frame.array, let kind = parts.first?.string else {
            logger.log("[tacky]", .error, "frame is not an array", ["bytes": String(text.utf8.count)])
            return
        }
        switch kind {
        case "result":
            guard let token = parts.count > 1 ? parts[1].int : nil else { return }
            resolve(token, kind: kind, .success(parts.count > 2 ? parts[2] : .null))

        case "error":
            guard let token = parts.count > 1 ? parts[1].int : nil else { return }
            let message = parts.count > 2 ? (parts[2].string ?? parts[2].serialized()) : "error"
            if let request = pending[token] {
                // its words name the arguments: bodies, addresses
                logger.log("[tacky]", .warn, "request failed", ["method": "\(request.module).\(request.method)", "token": String(token)])
            }
            resolve(token, kind: kind, .failure(TackyError.backend(message)))

        case "event":
            guard parts.count >= 3 else { return }
            let event = TackyEvent(
                module: parts[1].stringValue,
                name: parts[2].stringValue,
                args: parts.count > 3 ? parts[3] : .object([:])
            )
            handle(event)

        default:
            logger.log("[tacky]", .warn, "frame of unknown kind", ["bytes": String(text.utf8.count)])
        }
    }

    private func handle(_ event: TackyEvent) {
        if event.module == "backend", event.name == "Dead" {
            let reason = event.args["error"].stringValue
            deadReason = reason.isEmpty ? "backend died" : reason
            logger.log("[tacky]", .error, "backend dead")
            failAllPending(with: .dead(deadReason ?? ""))
        } else if event.module == "storage", event.name == "FoundPlaintext" {
            // libtacky 1.3.5: accounts.db opened with no key beside its
            // keyrings, which were moved aside; the store is plaintext now.
            // This app keeps it encrypted: never a quiet trace line.
            logger.log("[tacky]", .error, "store found in plaintext, keyrings moved aside", [
                "keyrings": String(event.args["keyrings"].arrayValue.count)
            ])
        } else if event.module == "error" {
            logger.log("[tacky]", .warn, "backend error event", [
                "method": "\(event.args["module"].stringValue).\(event.args["method"].stringValue)"
            ])
        } else {
            var metadata = ["event": "\(event.module).\(event.name)"]
            #if DEBUG
                // whose it is and which chat's, never what was said: several accounts' wakes read apart in the console
                for key in ["acc", "jid", "chat", "kind", "state", "count", "reason", "mention", "quiet", "silent", "muted", "mentions"] {
                    switch event.args[key] {
                    case .string(let value) where !value.isEmpty: metadata[key] = value
                    case .number(let value): metadata[key] = String(Int(value))
                    case .bool(let value): metadata[key] = value ? "1" : "0"
                    default: break
                    }
                }
            #endif
            logger.log("[tacky]", .trace, "event", metadata)
        }
        for continuation in subscribers.values {
            continuation.yield(event)
        }
    }

    private func resolve(_ token: Int, kind: String, _ result: Result<JSONValue, any Error>) {
        guard let request = take(token) else {
            logger.log("[tacky]", .warn, "reply to an unknown token", ["kind": kind, "token": String(token)])
            return
        }
        request.timeoutTask.cancel()
        for continuation in request.waiters.values {
            continuation.resume(with: result)
        }
    }

    /// The request off the books, and off its sharing key.
    private func take(_ token: Int) -> PendingRequest? {
        guard let request = pending.removeValue(forKey: token) else { return nil }
        if let key = request.sharedKey, sharedTokens[key] == token {
            sharedTokens[key] = nil
        }
        return request
    }

    private func timeOut(_ token: Int) {
        guard let request = take(token) else { return }
        logger.log("[tacky]", .error, "request unanswered", ["method": "\(request.module).\(request.method)", "token": String(token)])
        for continuation in request.waiters.values {
            continuation.resume(throwing: TackyError.timeout(module: request.module, method: request.method))
        }
    }

    /// One caller's task was cancelled: it stops waiting; the request is
    /// given up only when nobody waits for it any more.
    private func cancel(_ token: Int, waiter: UUID) {
        guard let continuation = pending[token]?.waiters.removeValue(forKey: waiter) else { return }
        // What `catch is CancellationError` expects of a cancelled task.
        continuation.resume(throwing: CancellationError())
        guard pending[token]?.waiters.isEmpty == true, let request = take(token) else { return }
        // Its reply, should one come, is then "reply to an unknown token".
        logger.log("[tacky]", .debug, "request cancelled by its task", ["method": "\(request.module).\(request.method)", "token": String(token)])
        request.timeoutTask.cancel()
    }

    private func failAllPending(with error: TackyError) {
        let requests = pending
        pending.removeAll()
        sharedTokens.removeAll()
        for request in requests.values {
            request.timeoutTask.cancel()
            for continuation in request.waiters.values {
                continuation.resume(throwing: error)
            }
        }
    }
}
