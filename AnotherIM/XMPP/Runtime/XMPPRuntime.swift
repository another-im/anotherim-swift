import another_logger_swift
import AnotherXMPPC
import Foundation

// MARK: - Runtime
actor XMPPRuntime {
    private(set) var clients: [XMPPClientID: ClientContext] = [:]
    private(set) var accountClients: [BareJID: XMPPClientID] = [:]
    let logger: LogSink

    private let logContext: XMPPLogContext
    private let runtime: OpaquePointer
    private var pump: XMPPEventPump?

    private let (eventStream, eventContinuation) = AsyncStream<CopiedXMPPEvent>.makeStream()
    private var eventConsumerTask: Task<Void, Never>?

    private var registrationSubmissions: [XMPPClientID: OwnedRegistrationSubmission] = [:]
    private var transferredCertificateTrust: [BareJID: [CertificateChallenge]] = [:]
    private var subscriptionRequests: [BareJID: Set<BareJID>] = [:]
    private var subscribers: [UUID: AsyncStream<XMPPEvent>.Continuation] = [:]
    private var operationClients: [XMPPOperationID: XMPPClientID] = [:]
    private var pendingOperations: [XMPPOperationID: PendingOperation] = [:]
    var pendingMessageSubmissions: [XMPPOperationID: PendingMessageSubmission] = [:]
    var pendingMessageDetails: [XMPPOperationID: PendingMessageDetail] = [:]
    private var completedOperations: [XMPPOperationID: CompletedOperation] = [:]
    private var completedOperationOrder: [XMPPOperationID] = []
    var httpUploadSlots: [XMPPOperationID: HTTPUploadSlot] = [:]
    private var nextClientID: UInt64 = 1
    private var nextOperationID: UInt64 = 1
    private var started = false
    private var shutdown = false

    init(logger: LogSink) throws {
        let logContext = XMPPLogContext(logger: logger)
        self.logContext = logContext
        self.logger = logger

        #if DEBUG
            axc_set_log_callback(
                anotherIMXMPPLogCallback,
                Unmanaged.passUnretained(logContext).toOpaque()
            )
        #else
            axc_set_log_callback(nil, nil)
        #endif

        try checkXMPP(axc_library_init())
        guard let runtime = axc_runtime_new(nil) else {
            axc_library_shutdown()
            throw XMPPError.from(code: AXC_ERROR_OUT_OF_MEMORY)
        }
        self.runtime = runtime
    }

    func start() throws {
        guard !shutdown else {
            throw XMPPError.from(code: AXC_ERROR_CLOSED)
        }
        guard !started else { return }

        try checkXMPP(axc_runtime_start(runtime))
        startEventConsumerIfNeeded()
        let continuation = eventContinuation
        let pump = XMPPEventPump(runtime: runtime) { copiedEvent in
            continuation.yield(copiedEvent)
        }
        self.pump = pump
        started = true
        pump.start()
    }

    func stop() {
        guard started else { return }
        removeAllClients()
        pump?.stop()
        pump = nil
        started = false
    }

    func close() async {
        guard !shutdown else { return }
        stop()
        eventContinuation.finish()
        await eventConsumerTask?.value
        eventConsumerTask = nil
        cancelAllPendingOperations()
        completedOperations.removeAll()
        completedOperationOrder.removeAll()
        axc_runtime_free(runtime)
        axc_set_log_callback(nil, nil)
        axc_library_shutdown()
        shutdown = true
    }

    private func startEventConsumerIfNeeded() {
        guard eventConsumerTask == nil else { return }
        let stream = eventStream
        eventConsumerTask = Task { [weak self] in
            for await copiedEvent in stream {
                guard let self else { return }
                await self.consume(copiedEvent)
            }
        }
    }

    func events() -> AsyncStream<XMPPEvent> {
        let subscriberID = UUID()
        return AsyncStream { continuation in
            subscribers[subscriberID] = continuation
            continuation.onTermination = { [weak self] _ in
                Task {
                    await self?.removeSubscriber(subscriberID)
                }
            }
        }
    }

    func state(for bareJID: BareJID) -> XMPPConnectionState {
        guard let clientID = accountClients[bareJID], let context = clients[clientID] else {
            return .stopped
        }
        return context.state
    }

    func pendingSubscriptionRequests(for bareJID: BareJID) -> [BareJID] {
        Array(subscriptionRequests[bareJID] ?? []).sorted()
    }

    func resolvePendingSubscriptionRequest(_ jid: BareJID, account: BareJID) {
        subscriptionRequests[account]?.remove(jid)
    }
}

// MARK: - Client ownership
extension XMPPRuntime {
    func addAccount(_ account: AccountRecord, applicationSupportURL: URL) throws -> XMPPClientID {
        if let existing = accountClients[account.bareJID] {
            return existing
        }

        let clientID = try addClient(
            account: account,
            applicationSupportURL: applicationSupportURL,
            mode: AXC_CLIENT_MODE_REGULAR,
            purpose: .account(account.bareJID),
            registrationServiceDomain: nil,
            registrationUsername: nil
        )
        accountClients[account.bareJID] = clientID
        return clientID
    }

    func addLoginClient(_ account: AccountRecord, applicationSupportURL: URL) throws -> XMPPClientID {
        try addClient(
            account: account,
            applicationSupportURL: applicationSupportURL,
            mode: AXC_CLIENT_MODE_LOGIN_ONLY,
            purpose: .login(account.bareJID),
            registrationServiceDomain: nil,
            registrationUsername: nil
        )
    }

    func addRegistrationClient(_ account: AccountRecord, applicationSupportURL: URL, serviceDomain: String, username: String) throws -> XMPPClientID {
        try addClient(
            account: account,
            applicationSupportURL: applicationSupportURL,
            mode: AXC_CLIENT_MODE_REGISTRATION_ONLY,
            purpose: .registration(serviceDomain: serviceDomain),
            registrationServiceDomain: serviceDomain,
            registrationUsername: username
        )
    }

    func promoteClient(
        _ clientID: XMPPClientID,
        to account: AccountRecord,
        applicationSupportURL: URL,
        trustedCertificates: [CertificateChallenge]
    ) throws -> XMPPClientID {
        guard accountClients[account.bareJID] == nil else {
            throw AccountManagementError.alreadyExists(account.bareJID)
        }

        try removeClient(clientID)
        if !trustedCertificates.isEmpty {
            transferredCertificateTrust[account.bareJID] = trustedCertificates
        }

        do {
            return try addAccount(
                account,
                applicationSupportURL: applicationSupportURL
            )
        } catch {
            transferredCertificateTrust.removeValue(forKey: account.bareJID)
            throw error
        }
    }

    func removeAccount(_ account: BareJID) throws {
        guard let clientID = accountClients[account] else {
            subscriptionRequests.removeValue(forKey: account)
            transferredCertificateTrust.removeValue(forKey: account)
            return
        }
        try removeClient(clientID)
    }

    func removeClient(_ clientID: XMPPClientID) throws {
        guard let context = clients[clientID] else { return }
        try checkXMPP(axc_runtime_remove_client(runtime, clientID.rawValue))

        clients.removeValue(forKey: clientID)
        if let account = context.purpose.account, accountClients[account] == clientID {
            subscriptionRequests.removeValue(forKey: account)
            transferredCertificateTrust.removeValue(forKey: account)
        }
        registrationSubmissions.removeValue(forKey: clientID)
        accountClients = accountClients.filter { $0.value != clientID }
        cancelPendingOperations(for: clientID)
        axc_client_free(context.pointer)
    }

    func removeAllClients() {
        let clientIDs = Array(clients.keys)
        for clientID in clientIDs {
            try? removeClient(clientID)
        }
    }

    private func addClient(
        account: AccountRecord,
        applicationSupportURL: URL,
        mode: axc_client_mode_t,
        purpose: XMPPClientPurpose,
        registrationServiceDomain: String?,
        registrationUsername: String?
    ) throws -> XMPPClientID {
        guard started else {
            throw XMPPError.from(code: AXC_ERROR_NOT_INITIALIZED)
        }

        let databaseURL = mode == AXC_CLIENT_MODE_REGULAR
            ? try account.xmppDatabaseURL(applicationSupportURL: applicationSupportURL)
            : nil
        let client = try makeClient(
            account: account,
            databaseURL: databaseURL,
            mode: mode,
            registrationServiceDomain: registrationServiceDomain,
            registrationUsername: registrationUsername
        )
        let clientID = allocateClientID()

        do {
            try checkXMPP(axc_runtime_add_client(runtime, clientID.rawValue, client))
        } catch {
            axc_client_free(client)
            throw error
        }

        clients[clientID] = ClientContext(
            pointer: client,
            purpose: purpose,
            state: .stopped,
            initialSyncFinished: false,
            activeAccountSyncID: nil
        )
        return clientID
    }
}

// MARK: - Actions
extension XMPPRuntime {
    @discardableResult
    func connect(_ clientID: XMPPClientID, timeoutMilliseconds: UInt32 = 45000) throws -> XMPPOperationID {
        try send(clientID) { action, operationID in
            axc_action_make_connect(action, operationID, timeoutMilliseconds)
        }
    }

    @discardableResult
    func disconnect(_ clientID: XMPPClientID) throws -> XMPPOperationID {
        try send(clientID, factory: axc_action_make_disconnect)
    }

    @discardableResult
    func approveCertificate(_ challenge: CertificateChallenge, for clientID: XMPPClientID) throws -> XMPPOperationID {
        try send(clientID) { action, operationID in
            axc_action_make_approve_certificate(action, operationID, challenge.id)
        }
    }

    @discardableResult
    func rejectCertificate(_ challenge: CertificateChallenge, for clientID: XMPPClientID) throws -> XMPPOperationID {
        try send(clientID) { action, operationID in
            axc_action_make_reject_certificate(action, operationID, challenge.id)
        }
    }

    @discardableResult
    func submitRegistration(values: [String: String], for clientID: XMPPClientID) throws -> XMPPOperationID {
        guard let submission = registrationSubmissions[clientID] else {
            throw XMPPError.from(code: AXC_ERROR_INVALID_ARGUMENT)
        }

        for (variable, value) in values {
            let variableCString = try TemporaryCString(variable)
            let valueCString = try TemporaryCString(value)
            var valuePointer: UnsafePointer<CChar>? = UnsafePointer(valueCString.pointer)
            let result = withUnsafePointer(to: &valuePointer) { valuesPointer in
                axc_registration_submission_set_values(
                    submission.pointer,
                    variableCString.pointer,
                    valuesPointer,
                    1
                )
            }
            try checkXMPP(result)
        }

        let operationID = try send(clientID) { action, operationID in
            axc_action_make_registration_submit(action, operationID, submission.pointer)
        }
        registrationSubmissions.removeValue(forKey: clientID)
        return operationID
    }

    func waitForCompletion(_ operationID: XMPPOperationID, clientID: XMPPClientID) async throws -> XMPPActionResult {
        guard operationClients[operationID] == clientID || completedOperations[operationID]?.clientID == clientID else {
            throw XMPPError.from(code: AXC_ERROR_NOT_FOUND)
        }

        if let completed = takeCompletedOperation(operationID, clientID: clientID) {
            return try completed.get()
        }

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                if let completed = takeCompletedOperation(operationID, clientID: clientID) {
                    continuation.resume(with: completed.mapError { $0 as any Error })
                    return
                }
                pendingOperations[operationID] = PendingOperation(
                    clientID: clientID,
                    continuation: continuation
                )
            }
        } onCancel: {
            Task {
                await self.cancelPendingOperation(operationID, error: CancellationError())
            }
        }
    }

    func suspendAccounts(excluding activeAccount: BareJID? = nil) {
        for (account, clientID) in accountClients
        where account != activeAccount && clients[clientID]?.state != .suspended
        {
            _ = try? send(clientID, factory: axc_action_make_suspend)
        }
    }

    func resumeAccounts() {
        for clientID in accountClients.values where clients[clientID]?.state == .suspended {
            _ = try? send(clientID, factory: axc_action_make_resume)
        }
    }

    func send(_ clientID: XMPPClientID, expectsActionResult: Bool = true, factory: (UnsafeMutablePointer<OpaquePointer?>, UInt64) -> axc_error_t) throws -> XMPPOperationID {
        guard clients[clientID] != nil else {
            throw XMPPError.from(code: AXC_ERROR_NOT_FOUND)
        }

        let operationID = allocateOperationID()
        var action: OpaquePointer?
        try checkXMPP(factory(&action, operationID.rawValue))
        guard let action else {
            throw XMPPError.from(code: AXC_ERROR_INTERNAL)
        }
        defer { axc_action_free(action) }

        try checkXMPP(axc_runtime_send(runtime, clientID.rawValue, action))
        if expectsActionResult {
            operationClients[operationID] = clientID
        }
        logger.log(
            "[to xmpp lib]",
            .trace,
            "queued client",
            [
                "cliend": "\(clientID.rawValue)",
                "operation": "\(operationID.rawValue)",
                "action": "\(axc_action_type(action).rawValue)"
            ],
            nil
        )

        return operationID
    }
}

// MARK: - Events
private extension XMPPRuntime {
    func consume(_ copiedEvent: CopiedXMPPEvent) {
        let rawEvent = copiedEvent.event
        let account = clients[rawEvent.clientID]?.purpose.account
        let event = XMPPEvent(
            clientID: rawEvent.clientID,
            account: account,
            sequence: rawEvent.sequence,
            kind: rawEvent.kind
        )
        if let submission = copiedEvent.registrationSubmission {
            registrationSubmissions[event.clientID] = submission
        }
        if autoApproveTransferredCertificate(for: event) {
            return
        }

        resolveMessageOperation(from: event)
        updateState(from: event)
        configureMessagingIfNeeded(for: event)
        acknowledgeReceiptIfNeeded(for: event)
        updateSubscriptionRequests(from: event)
        if case .httpUploadSlot(let slot) = event.kind {
            httpUploadSlots[slot.operationID] = slot
        }
        if case .actionResult(let result) = event.kind {
            resolveOperation(result, clientID: event.clientID)
        }

        var events: [XMPPEvent] = []
        if copiedEvent.snapshotHint == nil || !event.kind.isIgnored {
            events.append(event)
        }
        if let hint = copiedEvent.snapshotHint {
            do {
                let snapshotEvent = try snapshotEvent(
                    for: hint,
                    clientID: event.clientID,
                    account: account,
                    sequence: event.sequence
                )
                if let snapshotEvent {
                    events.append(snapshotEvent)
                }
            } catch let error as XMPPError {
                events.append(XMPPEvent(
                    clientID: event.clientID,
                    account: account,
                    sequence: event.sequence,
                    kind: .error(error)
                ))
            } catch {
                events.append(XMPPEvent(
                    clientID: event.clientID,
                    account: account,
                    sequence: event.sequence,
                    kind: .error(XMPPError.from(code: AXC_ERROR_INTERNAL))
                ))
            }
        }

        for publishedEvent in events {
            for continuation in subscribers.values {
                continuation.yield(publishedEvent)
            }

            logger.log(
                "[from xmpp lib]",
                .trace,
                "client event",
                [
                    "cliend": "\(publishedEvent.clientID.rawValue)",
                    "sequence": "\(publishedEvent.sequence)",
                    "kind": "\(String(describing: publishedEvent.kind))"
                ],
                nil
            )
        }
    }

    func acknowledgeReceiptIfNeeded(for event: XMPPEvent) {
        guard let account = event.account else { return }
        guard case .messageSemantic(let semantic) = event.kind else { return }
        guard semantic.kind == .receiptRequested else { return }
        guard semantic.direction == .inbound else { return }
        guard semantic.source == .direct else { return }
        _ = try? sendReceipt(for: semantic, account: account)
    }

    func configureMessagingIfNeeded(for event: XMPPEvent) {
        guard case .sessionReady = event.kind else { return }
        guard let account = event.account else { return }
        transferredCertificateTrust.removeValue(forKey: account)
        _ = try? setCarbonsEnabled(true, account: account)
    }

    func autoApproveTransferredCertificate(for event: XMPPEvent) -> Bool {
        guard let account = event.account else { return false }
        guard case .certificateChallenge(let challenge) = event.kind else { return false }
        guard
            transferredCertificateTrust[account]?.contains(where: { trusted in
                trusted.matchesEndpointAndFingerprint(challenge)
            }) == true
        else {
            return false
        }

        do {
            _ = try approveCertificate(challenge, for: event.clientID)
            return true
        } catch {
            return false
        }
    }

    func updateSubscriptionRequests(from event: XMPPEvent) {
        guard let account = event.account else { return }

        switch event.kind {
        case .subscriptionRequest(let jid):
            subscriptionRequests[account, default: []].insert(jid)

        case .subscriptionApproved(let jid), .subscriptionRemoved(let jid):
            subscriptionRequests[account]?.remove(jid)

        default:
            break
        }
    }

    func updateState(from event: XMPPEvent) {
        guard var context = clients[event.clientID] else { return }

        switch event.kind {
        case .stopped:
            context.activeAccountSyncID = nil
            context.state = .stopped

        case .started:
            context.activeAccountSyncID = nil
            context.state = .connecting

        case .tlsConnected, .saslSucceeded, .bound:
            context.state = .authenticating

        case .sessionReady:
            if context.activeAccountSyncID != nil {
                context.state = .synchronizing
            } else {
                context.state = context.initialSyncFinished ? .ready : .sessionReady
            }

        case .mamInitialReady:
            if !context.initialSyncFinished {
                context.state = .synchronizing
            }

        case .initialSyncComplete:
            context.initialSyncFinished = true
            context.activeAccountSyncID = nil
            context.state = .ready

        case .messageSyncStarted(let sync):
            guard sync.dialogJID == nil, sync.reason != .pagination else { break }
            context.activeAccountSyncID = sync.syncID
            context.state = .synchronizing

        case .messageSyncFinished(let sync):
            guard
                sync.dialogJID == nil,
                sync.reason != .pagination,
                context.activeAccountSyncID == sync.syncID
            else {
                break
            }
            context.activeAccountSyncID = nil
            if sync.reason != .initial || context.initialSyncFinished {
                context.state = .ready
            }

        case .messageSyncFailed(let sync, _):
            if let sync {
                guard
                    sync.dialogJID == nil,
                    sync.reason != .pagination,
                    context.activeAccountSyncID == sync.syncID
                else {
                    break
                }
                if sync.reason == .initial {
                    context.initialSyncFinished = true
                }
            } else {
                guard context.activeAccountSyncID != nil else { break }
                if !context.initialSyncFinished {
                    context.initialSyncFinished = true
                }
            }
            context.activeAccountSyncID = nil
            context.state = .ready

        case .lifecycleChanged(.ready):
            if context.activeAccountSyncID != nil {
                context.state = .synchronizing
            } else {
                context.state = context.initialSyncFinished ? .ready : .sessionReady
            }

        case .lifecycleChanged(.connecting):
            switch context.state {
            case .sessionReady, .synchronizing, .ready:
                break

            default:
                context.state = .connecting
            }

        case .lifecycleChanged(let state):
            if state == .stopped || state == .suspended {
                context.activeAccountSyncID = nil
            }
            context.state = state

        case .disconnected(let error):
            context.activeAccountSyncID = nil
            context.state = error.map(XMPPConnectionState.failed) ?? .stopped

        case .error(let error):
            guard
                error.operationID == 0,
                pendingMessageSubmissions.isEmpty,
                pendingMessageDetails.isEmpty
            else {
                break
            }
            context.activeAccountSyncID = nil
            context.state = .failed(error)

        case .saslFailed(let error), .registrationFailed(let error):
            context.activeAccountSyncID = nil
            context.state = .failed(error)

        default:
            break
        }

        clients[event.clientID] = context
    }

    func resolveMessageOperation(from event: XMPPEvent) {
        switch event.kind {
        case .messageChanged(let change) where change.type != .read:
            let matching = pendingMessageSubmissions.filter { _, pending in
                pending.clientID == event.clientID && pending.localID == change.localID
            }
            for (operationID, pending) in matching {
                pendingMessageSubmissions.removeValue(forKey: operationID)
                pending.continuation.resume(returning: MessageSendHandle(localID: pending.localID))
            }

        case .messageDetailLoaded(let detail):
            guard let pending = pendingMessageDetails.removeValue(forKey: detail.operationID) else { return }
            guard pending.clientID == event.clientID else {
                pending.continuation.resume(throwing: XMPPError.from(code: AXC_ERROR_INTERNAL))
                return
            }
            pending.continuation.resume(returning: detail.message)

        case .actionResult(let result) where result.status == .failed || result.status == .cancelled:
            if let pending = pendingMessageSubmissions.removeValue(forKey: result.operationID) {
                pending.continuation.resume(throwing: result.error ?? XMPPError.from(code: AXC_ERROR_INTERRUPTED))
            }
            if let pending = pendingMessageDetails.removeValue(forKey: result.operationID) {
                pending.continuation.resume(throwing: result.error ?? XMPPError.from(code: AXC_ERROR_INTERRUPTED))
            }

        default:
            break
        }
    }

    func resolveOperation(_ result: XMPPActionResult, clientID: XMPPClientID) {
        guard result.status != .accepted else { return }
        guard operationClients[result.operationID] == clientID else { return }
        operationClients.removeValue(forKey: result.operationID)

        let outcome: Result<XMPPActionResult, XMPPError>
        if let error = result.error {
            outcome = .failure(error)
        } else if result.status == .failed || result.status == .cancelled {
            outcome = .failure(XMPPError.from(code: AXC_ERROR_INTERRUPTED))
        } else {
            outcome = .success(result)
        }

        if let pending = pendingOperations.removeValue(forKey: result.operationID) {
            pending.continuation.resume(with: outcome.mapError { $0 as any Error })
        } else {
            storeCompletedOperation(
                outcome,
                operationID: result.operationID,
                clientID: clientID
            )
        }
    }

    func cancelPendingOperations(for clientID: XMPPClientID) {
        let operationIDs = operationClients.compactMap { operationID, owner in
            owner == clientID ? operationID : nil
        }
        let error = XMPPError.from(code: AXC_ERROR_INTERRUPTED)
        let submissions = pendingMessageSubmissions.filter { $0.value.clientID == clientID }
        let details = pendingMessageDetails.filter { $0.value.clientID == clientID }
        for (operationID, pending) in submissions {
            pendingMessageSubmissions.removeValue(forKey: operationID)
            pending.continuation.resume(throwing: error)
        }
        for (operationID, pending) in details {
            pendingMessageDetails.removeValue(forKey: operationID)
            pending.continuation.resume(throwing: error)
        }
        for operationID in operationIDs {
            operationClients.removeValue(forKey: operationID)
            httpUploadSlots.removeValue(forKey: operationID)
            if let pending = pendingOperations.removeValue(forKey: operationID) {
                pending.continuation.resume(throwing: error)
            } else {
                storeCompletedOperation(
                    .failure(error),
                    operationID: operationID,
                    clientID: clientID
                )
            }
        }
    }

    func cancelAllPendingOperations() {
        let error = XMPPError.from(code: AXC_ERROR_INTERRUPTED)
        let pending = pendingOperations
        let submissions = pendingMessageSubmissions
        let details = pendingMessageDetails
        pendingOperations.removeAll()
        pendingMessageSubmissions.removeAll()
        pendingMessageDetails.removeAll()
        operationClients.removeAll()
        httpUploadSlots.removeAll()
        for operation in pending.values {
            operation.continuation.resume(throwing: error)
        }
        for submission in submissions.values {
            submission.continuation.resume(throwing: error)
        }
        for detail in details.values {
            detail.continuation.resume(throwing: error)
        }
    }

    func cancelPendingOperation(_ operationID: XMPPOperationID, error: any Error) {
        httpUploadSlots.removeValue(forKey: operationID)
        guard let pending = pendingOperations.removeValue(forKey: operationID) else { return }
        pending.continuation.resume(throwing: error)
    }

    func storeCompletedOperation(_ result: Result<XMPPActionResult, XMPPError>, operationID: XMPPOperationID, clientID: XMPPClientID) {
        completedOperations[operationID] = CompletedOperation(
            clientID: clientID,
            result: result
        )
        completedOperationOrder.append(operationID)
        while completedOperationOrder.count > 256 {
            let expired = completedOperationOrder.removeFirst()
            completedOperations.removeValue(forKey: expired)
        }
    }

    func takeCompletedOperation(_ operationID: XMPPOperationID, clientID: XMPPClientID) -> Result<XMPPActionResult, XMPPError>? {
        guard completedOperations[operationID]?.clientID == clientID else { return nil }
        guard let completed = completedOperations.removeValue(forKey: operationID) else { return nil }
        completedOperationOrder.removeAll { $0 == operationID }
        return completed.result
    }

    func removeSubscriber(_ id: UUID) {
        subscribers.removeValue(forKey: id)
    }

    func allocateClientID() -> XMPPClientID {
        defer { nextClientID += 1 }
        return XMPPClientID(rawValue: nextClientID)
    }

    func allocateOperationID() -> XMPPOperationID {
        defer { nextOperationID += 1 }
        return XMPPOperationID(rawValue: nextOperationID)
    }
}

private extension XMPPEventKind {
    var isIgnored: Bool {
        if case .ignored = self {
            return true
        }
        return false
    }
}

// MARK: - C configuration
private extension XMPPRuntime {
    func makeClient(
        account: AccountRecord,
        databaseURL: URL?,
        mode: axc_client_mode_t,
        registrationServiceDomain: String?,
        registrationUsername: String?
    ) throws -> OpaquePointer {
        let jid = try TemporaryCString(account.bareJID.rawValue)
        let password = try TemporaryCString(account.password)
        let databasePath = try databaseURL.map { try TemporaryCString($0.path) }
        let softwareName = try TemporaryCString("another.im iOS")
        let softwareVersion = try TemporaryCString(AppVersion.version)
        let operatingSystem = try TemporaryCString("iOS")
        let identityCategory = try TemporaryCString("client")
        let identityType = try TemporaryCString("phone")
        let identityName = try TemporaryCString("another.im")
        let capsNode = try TemporaryCString("https://another.im/ios")
        let serviceDomain = try registrationServiceDomain.map(TemporaryCString.init)
        let username = try registrationUsername.map(TemporaryCString.init)

        var config = axc_client_config_t()
        config.mode = mode
        config.jid = mode == AXC_CLIENT_MODE_REGISTRATION_ONLY ? nil : jid.constPointer
        config.password = mode == AXC_CLIENT_MODE_REGISTRATION_ONLY ? nil : password.constPointer
        config.registration.service_domain = serviceDomain?.constPointer
        config.registration.username_hint = username?.constPointer
        config.registration.password_hint = mode == AXC_CLIENT_MODE_REGISTRATION_ONLY ? password.constPointer : nil
        config.user_agent.software_name = softwareName.constPointer
        config.user_agent.software_version = softwareVersion.constPointer
        config.user_agent.os = operatingSystem.constPointer
        config.user_agent.identity_category = identityCategory.constPointer
        config.user_agent.identity_type = identityType.constPointer
        config.user_agent.identity_name = identityName.constPointer
        config.user_agent.caps_node = capsNode.constPointer
        config.database.kind = databaseURL == nil
            ? AXC_DATABASE_LOCATION_MEMORY
            : AXC_DATABASE_LOCATION_FILE
        config.database.location = databasePath?.constPointer
        config.certificate_challenge_timeout_ms = 60000
        if mode == AXC_CLIENT_MODE_REGULAR {
            config.calls.media_mask = (XMPPCallMedia.audio.union(.video)).rawValue
            config.calls.feature_mask = XMPPCallFeatures.webRTC.rawValue
        }

        var client: OpaquePointer?
        let result = account.xmppDatabaseKey.withUnsafeBytes { keyBuffer in
            config.database.key = keyBuffer.baseAddress?.assumingMemoryBound(to: UInt8.self)
            config.database.key_length = keyBuffer.count
            return axc_client_create(&config, &client)
        }
        try checkXMPP(result)

        guard let client else {
            throw XMPPError.from(code: AXC_ERROR_INTERNAL)
        }

        if let databaseURL {
            do {
                try FileManager.default.setAttributes(
                    [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                    ofItemAtPath: databaseURL.path
                )
            } catch {
                axc_client_free(client)
                throw error
            }
        }
        return client
    }
}
