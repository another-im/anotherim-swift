import another_logger_swift
import AnotherXMPPC
import Foundation

actor XMPPRuntime {
    private(set) var clients: [XMPPClientID: ClientContext] = [:]
    private(set) var accountClients: [BareJID: XMPPClientID] = [:]
    let logger: LogSink

    private let logContext: XMPPLogContext
    let runtime: OpaquePointer
    private var pumps: [XMPPClientID: XMPPEventPump] = [:]
    private let (eventStream, eventContinuation) = AsyncStream<CopiedXMPPEvent>.makeStream()
    private var eventConsumerTask: Task<Void, Never>?
    private var subscriptionRequests: [BareJID: Set<BareJID>] = [:]
    private var subscribers: [UUID: AsyncStream<XMPPEvent>.Continuation] = [:]
    private var operationClients: [XMPPOperationID: XMPPClientID] = [:]
    private var pendingOperations: [XMPPOperationID: PendingOperation] = [:]
    private var completedOperations: [XMPPOperationID: CompletedOperation] = [:]
    private var completedOperationOrder: [XMPPOperationID] = []
    private var suspendingClients: [XMPPClientID: XMPPOperationID] = [:]
    private var resumingClients: [XMPPClientID: XMPPOperationID] = [:]
    private var desiredSuspendedClients: Set<XMPPClientID> = []
    var httpUploadSlots: [XMPPOperationID: HTTPUploadSlot] = [:]
    private var nextClientID: UInt64 = 1
    private var nextOperationID: UInt64 = 1
    private var localSequence: UInt64 = 1
    private var deliveryReceiptsEnabled = true
    private var applicationActive = true
    private var started = false
    private var shutdown = false

    init(logger: LogSink) throws {
        let logContext = XMPPLogContext(logger: logger)
        self.logContext = logContext
        self.logger = logger

        try checkXMPP(axc_library_init())
        var runtimePointer: OpaquePointer?
        do {
            try checkXMPP(axc_runtime_create(1024, 256, &runtimePointer))
        } catch {
            axc_library_shutdown()
            throw error
        }
        guard let runtimePointer else {
            axc_library_shutdown()
            throw XMPPError.from(code: AXC_STATUS_INTERNAL)
        }
        runtime = runtimePointer
    }

    func setDeliveryReceiptsEnabled(_ enabled: Bool) {
        deliveryReceiptsEnabled = enabled
        for clientID in accountClients.values {
            guard let client = clients[clientID]?.pointer else { continue }
            _ = axc_client_message_set_delivery_receipts_enabled(client, enabled)
        }
    }

    func start() throws {
        guard !shutdown else {
            throw XMPPError.from(code: AXC_STATUS_CLOSED)
        }
        guard !started else { return }
        try checkXMPP(axc_runtime_start(runtime))
        startEventConsumerIfNeeded()
        started = true
    }

    func stop() async {
        guard started else { return }
        await removeAllClients()
        _ = axc_runtime_stop(runtime)
        started = false
    }

    func close() async {
        guard !shutdown else { return }
        await stop()
        eventContinuation.finish()
        await eventConsumerTask?.value
        eventConsumerTask = nil
        cancelAllPendingOperations()
        completedOperations.removeAll()
        completedOperationOrder.removeAll()
        var runtimePointer: OpaquePointer? = runtime
        _ = axc_runtime_destroy(&runtimePointer)
        axc_library_shutdown()
        shutdown = true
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
}

// MARK: - Client ownership
extension XMPPRuntime {
    func addAccount(
        _ account: AccountRecord,
        applicationSupportURL: URL,
        preferredEndpoint: axc_client_endpoint_t? = nil
    ) throws -> XMPPClientID {
        if let existing = accountClients[account.bareJID] {
            return existing
        }
        let clientID = try addClient(
            account: account,
            applicationSupportURL: applicationSupportURL,
            mode: AXC_CLIENT_MODE_REGULAR,
            purpose: .account(account.bareJID),
            registrationServiceDomain: nil,
            registrationUsername: nil,
            preferredEndpoint: preferredEndpoint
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

    func addRegistrationClient(
        _ account: AccountRecord,
        applicationSupportURL: URL,
        serviceDomain: String,
        username: String
    ) throws -> XMPPClientID {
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
        applicationSupportURL: URL
    ) async throws -> XMPPClientID {
        guard accountClients[account.bareJID] == nil else {
            throw AccountManagementError.alreadyExists(account.bareJID)
        }
        let client = try requiredClientPointer(for: clientID)
        var preferredEndpoint = axc_client_endpoint_t()
        try checkXMPP(axc_client_endpoint_snapshot(client, &preferredEndpoint))

        try await removeClient(clientID)
        return try addAccount(
            account,
            applicationSupportURL: applicationSupportURL,
            preferredEndpoint: preferredEndpoint
        )
    }

    func removeAccount(_ account: BareJID) async throws {
        guard let clientID = accountClients[account] else {
            subscriptionRequests.removeValue(forKey: account)
            return
        }
        try await removeClient(clientID)
    }

    func removeClient(_ clientID: XMPPClientID) async throws {
        guard let context = clients[clientID] else { return }
        try await disconnectBeforeDestroy(clientID)
        pumps[clientID]?.stop()
        cancelPendingOperations(for: clientID)

        var clientPointer: OpaquePointer? = context.pointer
        let clock = ContinuousClock()
        let destroyDeadline = clock.now.advanced(by: .seconds(5))
        while true {
            let status = axc_client_destroy(&clientPointer)
            if status == AXC_STATUS_OK {
                break
            }
            guard status == AXC_STATUS_BUSY else {
                try checkXMPP(status)
                break
            }
            guard clock.now < destroyDeadline else {
                throw XMPPError.from(code: AXC_STATUS_TIMEOUT)
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        guard clientPointer == nil else {
            throw XMPPError.from(code: AXC_STATUS_INTERNAL)
        }

        pumps.removeValue(forKey: clientID)
        suspendingClients.removeValue(forKey: clientID)
        resumingClients.removeValue(forKey: clientID)
        desiredSuspendedClients.remove(clientID)
        clients.removeValue(forKey: clientID)
        if let account = context.purpose.account, accountClients[account] == clientID {
            accountClients.removeValue(forKey: account)
            subscriptionRequests.removeValue(forKey: account)
        }
    }

    func removeAllClients() async {
        for clientID in Array(clients.keys) {
            try? await removeClient(clientID)
        }
    }

    private func disconnectBeforeDestroy(_ clientID: XMPPClientID) async throws {
        guard clients[clientID]?.state != .stopped else { return }

        let operationID = try disconnect(clientID)
        _ = try await waitForCompletion(operationID, clientID: clientID)

        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(5))
        while clients[clientID]?.state != .stopped {
            guard clock.now < deadline else {
                throw XMPPError.from(code: AXC_STATUS_TIMEOUT)
            }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    private func addClient(
        account: AccountRecord,
        applicationSupportURL: URL,
        mode: axc_client_mode_t,
        purpose: XMPPClientPurpose,
        registrationServiceDomain: String?,
        registrationUsername: String?,
        preferredEndpoint: axc_client_endpoint_t? = nil
    ) throws -> XMPPClientID {
        guard started else {
            throw XMPPError.from(code: AXC_STATUS_NOT_INITIALIZED)
        }
        let databaseURL = try account.xmppDatabaseURL(applicationSupportURL: applicationSupportURL)
        let client = try makeClient(
            account: account,
            databaseURL: databaseURL,
            mode: mode,
            registrationServiceDomain: registrationServiceDomain,
            registrationUsername: registrationUsername,
            preferredEndpoint: preferredEndpoint
        )
        if mode == AXC_CLIENT_MODE_REGULAR {
            let status = axc_client_message_set_delivery_receipts_enabled(
                client,
                deliveryReceiptsEnabled
            )
            if status != AXC_STATUS_OK {
                var clientPointer: OpaquePointer? = client
                _ = axc_client_destroy(&clientPointer)
                throw XMPPError.from(code: status)
            }
        }
        let clientID = allocateClientID()
        clients[clientID] = ClientContext(
            pointer: client,
            purpose: purpose,
            state: .stopped,
            initialSyncFinished: false
        )
        let continuation = eventContinuation
        let pump = XMPPEventPump(clientID: clientID, client: client) { copiedEvent in
            continuation.yield(copiedEvent)
        }
        pumps[clientID] = pump
        pump.start()
        return clientID
    }
}

// MARK: - Lifecycle operations
extension XMPPRuntime {
    @discardableResult
    func connect(_ clientID: XMPPClientID, timeoutMilliseconds _: UInt32 = 45000) throws -> XMPPOperationID {
        if clients[clientID]?.purpose.account != nil {
            let activity = applicationActive ? AXC_CLIENT_ACTIVITY_ACTIVE : AXC_CLIENT_ACTIVITY_INACTIVE
            _ = try perform(clientID) { client, operationID in
                axc_client_set_activity(client, operationID, activity)
            }
        }
        return try perform(clientID, operation: axc_client_start)
    }

    @discardableResult
    func disconnect(_ clientID: XMPPClientID) throws -> XMPPOperationID {
        try perform(clientID, operation: axc_client_disconnect)
    }

    @discardableResult
    func approveCertificate(_ challenge: CertificateChallenge, for clientID: XMPPClientID) throws -> XMPPOperationID {
        try perform(clientID) { client, operationID in
            axc_client_approve_certificate_challenge(client, operationID, challenge.id)
        }
    }

    @discardableResult
    func rejectCertificate(_ challenge: CertificateChallenge, for clientID: XMPPClientID) throws -> XMPPOperationID {
        try perform(clientID) { client, operationID in
            axc_client_reject_certificate_challenge(client, operationID, challenge.id)
        }
    }

    @discardableResult
    func selectRegistrationFlow(
        _ identifier: String,
        for clientID: XMPPClientID
    ) throws -> XMPPOperationID {
        let identifier = try TemporaryCString(identifier)
        return try perform(clientID) { client, operationID in
            axc_client_registration_select(client, operationID, identifier.constPointer)
        }
    }

    func submitRegistration(values: [String: String], for clientID: XMPPClientID) throws -> XMPPOperationID {
        try submitRegistration(
            values: values.mapValues { [$0] },
            for: clientID
        )
    }

    func submitRegistration(
        values: [String: [String]],
        for clientID: XMPPClientID
    ) throws -> XMPPOperationID {
        let client = try requiredClientPointer(for: clientID)
        var snapshotPointer: OpaquePointer?
        try checkXMPP(axc_client_registration_snapshot(client, &snapshotPointer))
        guard let snapshotPointer else {
            throw XMPPError.from(code: AXC_STATUS_INTERNAL)
        }
        defer {
            var pointer: OpaquePointer? = snapshotPointer
            axc_registration_snapshot_free(&pointer)
        }

        let submissions = try values.sorted { $0.key < $1.key }.map {
            try RegistrationFieldSubmission(variable: $0.key, values: $0.value)
        }
        let fields = submissions.map(\.field)
        return try perform(clientID) { client, operationID in
            fields.withUnsafeBufferPointer { buffer in
                axc_client_registration_submit_fields(
                    client,
                    operationID,
                    snapshotPointer,
                    buffer.baseAddress,
                    buffer.count
                )
            }
        }
    }

    func waitForCompletion(
        _ operationID: XMPPOperationID,
        clientID: XMPPClientID
    ) async throws -> XMPPActionResult {
        guard operationClients[operationID] == clientID || completedOperations[operationID]?.clientID == clientID else {
            throw XMPPError.from(code: AXC_STATUS_NOT_FOUND)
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

    func setApplicationActive(_ active: Bool) {
        applicationActive = active
        for (account, clientID) in accountClients {
            dispatchActivity(clientID, account: account, active: active)
        }
    }

    func suspendAccounts(excluding activeAccount: BareJID? = nil) {
        for (account, clientID) in accountClients {
            guard account != activeAccount else {
                desiredSuspendedClients.remove(clientID)
                continue
            }
            desiredSuspendedClients.insert(clientID)
            dispatchSuspend(clientID, account: account)
        }
    }

    func resumeAccounts() {
        for (account, clientID) in accountClients {
            desiredSuspendedClients.remove(clientID)
            guard clients[clientID]?.state == .suspended else { continue }
            dispatchResume(clientID, account: account)
        }
    }

    private func dispatchActivity(_ clientID: XMPPClientID, account: BareJID, active: Bool) {
        let activity = active ? AXC_CLIENT_ACTIVITY_ACTIVE : AXC_CLIENT_ACTIVITY_INACTIVE
        do {
            _ = try perform(clientID) { client, operationID in
                axc_client_set_activity(client, operationID, activity)
            }
        } catch {
            logger.log(
                "[lifecycle]",
                .error,
                "activity dispatch failed",
                [
                    "account": account.rawValue,
                    "client": String(clientID.rawValue),
                    "error": error.localizedDescription
                ],
                nil
            )
        }
    }

    private func dispatchSuspend(_ clientID: XMPPClientID, account: BareJID) {
        guard suspendingClients[clientID] == nil else { return }
        guard let state = clients[clientID]?.state, state != .stopped else { return }
        guard state != .suspended || resumingClients[clientID] != nil else { return }
        do {
            suspendingClients[clientID] = try perform(clientID, operation: axc_client_suspend)
        } catch {
            logger.log(
                "[lifecycle]",
                .error,
                "suspend dispatch failed",
                [
                    "account": account.rawValue,
                    "client": String(clientID.rawValue),
                    "error": error.localizedDescription
                ],
                nil
            )
        }
    }

    private func dispatchResume(_ clientID: XMPPClientID, account: BareJID) {
        guard resumingClients[clientID] == nil else { return }
        do {
            resumingClients[clientID] = try perform(clientID, operation: axc_client_resume)
            logger.log(
                "[lifecycle]",
                .trace,
                "resume queued",
                [
                    "account": account.rawValue,
                    "client": String(clientID.rawValue)
                ],
                nil
            )
        } catch {
            logger.log(
                "[lifecycle]",
                .error,
                "resume dispatch failed",
                [
                    "account": account.rawValue,
                    "client": String(clientID.rawValue),
                    "error": error.localizedDescription
                ],
                nil
            )
        }
    }

    @discardableResult
    func perform(
        _ clientID: XMPPClientID,
        operation: (OpaquePointer, UInt64) -> axc_status_t
    ) throws -> XMPPOperationID {
        let client = try requiredClientPointer(for: clientID)
        let operationID = allocateOperationID()
        operationClients[operationID] = clientID
        let result = operation(client, operationID.rawValue)
        if result != AXC_STATUS_OK {
            operationClients.removeValue(forKey: operationID)
            throw XMPPError.from(code: result, operationID: operationID.rawValue)
        }
        return operationID
    }

    @discardableResult
    func completeLocalOperation(_ clientID: XMPPClientID) throws -> XMPPOperationID {
        guard clients[clientID] != nil else {
            throw XMPPError.from(code: AXC_STATUS_NOT_FOUND)
        }
        let operationID = allocateOperationID()
        let result = XMPPActionResult(
            operationID: operationID,
            actionType: 0,
            status: .completed,
            error: nil
        )
        operationClients[operationID] = clientID
        resolveOperation(result, clientID: clientID)
        publishLocal(clientID: clientID, kind: .actionResult(result))
        return operationID
    }
}

// MARK: - Events
extension XMPPRuntime {
    func consume(_ copiedEvent: CopiedXMPPEvent) {
        let rawEvent = copiedEvent.event
        let account = clients[rawEvent.clientID]?.purpose.account
        let event = XMPPEvent(
            clientID: rawEvent.clientID,
            account: account,
            sequence: rawEvent.sequence,
            kind: rawEvent.kind
        )

        if let result = copiedEvent.operationResult {
            updateLifecycleOperation(result, clientID: event.clientID)
            resolveOperation(result, clientID: event.clientID)
        }
        updateState(from: event)
        updateSubscriptionRequests(from: event)
        if case .httpUploadSlot(let slot) = event.kind {
            httpUploadSlots[slot.operationID] = slot
        }

        if !event.kind.isIgnored {
            publish(event)
        }
        for hint in copiedEvent.snapshotHints {
            do {
                for snapshotEvent in try snapshotEvents(
                    for: hint,
                    clientID: event.clientID,
                    account: account,
                    sequence: event.sequence
                ) {
                    publish(snapshotEvent)
                }
            } catch let error as XMPPError {
                publish(XMPPEvent(
                    clientID: event.clientID,
                    account: account,
                    sequence: event.sequence,
                    kind: .error(error)
                ))
            } catch {
                publish(XMPPEvent(
                    clientID: event.clientID,
                    account: account,
                    sequence: event.sequence,
                    kind: .error(XMPPError.from(code: AXC_STATUS_INTERNAL))
                ))
            }
        }
        if let result = copiedEvent.operationResult, !event.kind.isActionResult {
            publish(XMPPEvent(
                clientID: event.clientID,
                account: account,
                sequence: event.sequence,
                kind: .actionResult(result)
            ))
        }
    }

    func publish(_ event: XMPPEvent) {
        for continuation in subscribers.values {
            continuation.yield(event)
        }
        logger.log(
            "[from xmpp lib]",
            .trace,
            "client event",
            [
                "client": "\(event.clientID.rawValue)",
                "sequence": "\(event.sequence)",
                "kind": "\(String(describing: event.kind))"
            ],
            nil
        )
    }

    func publishLocal(clientID: XMPPClientID, kind: XMPPEventKind) {
        let account = clients[clientID]?.purpose.account
        let event = XMPPEvent(
            clientID: clientID,
            account: account,
            sequence: localSequence,
            kind: kind
        )
        localSequence += 1
        publish(event)
    }

    func updateSubscriptionRequests(from event: XMPPEvent) {
        guard let account = event.account else { return }
        switch event.kind {
        case .presenceChanged(let snapshot):
            subscriptionRequests[account] = Set(
                snapshot.contacts.filter(\.pendingInboundSubscription).map(\.jid)
            )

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
        var resumeAfterSuspend = false
        var suspendAfterResume = false
        switch event.kind {
        case .sessionReady:
            context.state = context.initialSyncFinished ? .ready : .sessionReady

        case .initialSyncComplete:
            context.initialSyncFinished = true
            context.state = .ready

        case .lifecycleChanged(let state):
            context.state = state
            context.initialSyncFinished = state == .ready
            if state == .suspended {
                resumeAfterSuspend = !desiredSuspendedClients.contains(event.clientID)
            } else {
                resumingClients.removeValue(forKey: event.clientID)
                suspendAfterResume = desiredSuspendedClients.contains(event.clientID)
                    && suspendingClients[event.clientID] == nil
            }

        case .disconnected(let error):
            let interruptedSuspend = error?.code == Int32(AXC_STATUS_INTERRUPTED.rawValue)
                && suspendingClients.removeValue(forKey: event.clientID) != nil
            if !interruptedSuspend {
                resumingClients.removeValue(forKey: event.clientID)
                context.state = error.map(XMPPConnectionState.failed) ?? .stopped
            }

        case .saslFailed(let error), .registrationFailed(let error):
            resumingClients.removeValue(forKey: event.clientID)
            context.state = .failed(error)

        default:
            break
        }
        clients[event.clientID] = context

        guard let account = context.purpose.account else { return }
        if resumeAfterSuspend {
            dispatchResume(event.clientID, account: account)
        } else if suspendAfterResume {
            dispatchSuspend(event.clientID, account: account)
        }
    }

    func updateLifecycleOperation(_ result: XMPPActionResult, clientID: XMPPClientID) {
        guard result.status == .failed || result.status == .cancelled else { return }
        if suspendingClients[clientID] == result.operationID {
            suspendingClients.removeValue(forKey: clientID)
        }
        if resumingClients[clientID] == result.operationID {
            resumingClients.removeValue(forKey: clientID)
        }
    }

    func resolveOperation(_ result: XMPPActionResult, clientID: XMPPClientID) {
        guard operationClients[result.operationID] == clientID else { return }
        operationClients.removeValue(forKey: result.operationID)
        let resolved: Result<XMPPActionResult, XMPPError>
        if result.status == .failed || result.status == .cancelled {
            resolved = .failure(result.error ?? XMPPError.from(code: AXC_STATUS_INTERNAL))
        } else {
            resolved = .success(result)
        }
        if let pending = pendingOperations.removeValue(forKey: result.operationID) {
            pending.continuation.resume(with: resolved.mapError { $0 as any Error })
        } else {
            storeCompletedOperation(resolved, operationID: result.operationID, clientID: clientID)
        }
        httpUploadSlots.removeValue(forKey: result.operationID)
    }
}

// MARK: - Operation bookkeeping
extension XMPPRuntime {
    func cancelPendingOperations(for clientID: XMPPClientID) {
        let error = XMPPError.from(code: AXC_STATUS_INTERRUPTED)
        let operationIDs = operationClients.compactMap { $0.value == clientID ? $0.key : nil }
        for operationID in operationIDs {
            operationClients.removeValue(forKey: operationID)
            httpUploadSlots.removeValue(forKey: operationID)
            if let pending = pendingOperations.removeValue(forKey: operationID) {
                pending.continuation.resume(throwing: error)
            } else {
                storeCompletedOperation(.failure(error), operationID: operationID, clientID: clientID)
            }
        }
    }

    func cancelAllPendingOperations() {
        let error = XMPPError.from(code: AXC_STATUS_INTERRUPTED)
        let pending = pendingOperations
        pendingOperations.removeAll()
        operationClients.removeAll()
        httpUploadSlots.removeAll()
        for operation in pending.values {
            operation.continuation.resume(throwing: error)
        }
    }

    func cancelPendingOperation(_ operationID: XMPPOperationID, error: any Error) {
        httpUploadSlots.removeValue(forKey: operationID)
        guard let pending = pendingOperations.removeValue(forKey: operationID) else { return }
        pending.continuation.resume(throwing: error)
    }

    func storeCompletedOperation(
        _ result: Result<XMPPActionResult, XMPPError>,
        operationID: XMPPOperationID,
        clientID: XMPPClientID
    ) {
        completedOperations[operationID] = CompletedOperation(clientID: clientID, result: result)
        completedOperationOrder.append(operationID)
        while completedOperationOrder.count > 256 {
            completedOperations.removeValue(forKey: completedOperationOrder.removeFirst())
        }
    }

    func takeCompletedOperation(
        _ operationID: XMPPOperationID,
        clientID: XMPPClientID
    ) -> Result<XMPPActionResult, XMPPError>? {
        guard completedOperations[operationID]?.clientID == clientID else { return nil }
        guard let completed = completedOperations.removeValue(forKey: operationID) else { return nil }
        completedOperationOrder.removeAll { $0 == operationID }
        return completed.result
    }

    func removeSubscriber(_ subscriberID: UUID) {
        subscribers.removeValue(forKey: subscriberID)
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
        if case .ignored = self { return true }
        return false
    }

    var isActionResult: Bool {
        if case .actionResult = self { return true }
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
        registrationUsername: String?,
        preferredEndpoint: axc_client_endpoint_t?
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
        let statusMessage = try account.statusMessage.map(TemporaryCString.init)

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
        config.initial_presence.status = statusMessage?.constPointer
        config.database.location = databaseURL == nil ? AXC_DATABASE_MEMORY : AXC_DATABASE_FILE
        config.database.path = databasePath?.constPointer
        config.certificate_challenge_timeout_ms = 60000
        if mode == AXC_CLIENT_MODE_REGULAR {
            config.calls.media_mask = XMPPCallMedia.audio.union(.video).rawValue
            config.calls.feature_mask = XMPPCallFeatures.webRTC.rawValue
        }
        #if DEBUG
            config.log_context = Unmanaged.passUnretained(logContext).toOpaque()
            config.log = anotherIMXMPPLogCallback
        #endif

        let creation = account.xmppDatabaseKey.withUnsafeBytes { keyBuffer -> (axc_status_t, OpaquePointer?) in
            var localConfig = config
            localConfig.database.key = keyBuffer.baseAddress
            localConfig.database.key_length = keyBuffer.count

            var client: OpaquePointer?
            let status: axc_status_t
            if var preferredEndpoint {
                status = axc_client_create_with_preferred_endpoint(
                    runtime,
                    &localConfig,
                    &preferredEndpoint,
                    &client
                )
            } else {
                status = axc_client_create(runtime, &localConfig, &client)
            }
            return (status, client)
        }

        try checkXMPP(creation.0)
        guard let client = creation.1 else {
            throw XMPPError.from(code: AXC_STATUS_INTERNAL)
        }

        if let databaseURL {
            do {
                try FileManager.default.setAttributes(
                    [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                    ofItemAtPath: databaseURL.path
                )
            } catch {
                var clientPointer: OpaquePointer? = client
                _ = axc_client_destroy(&clientPointer)
                throw error
            }
        }
        return client
    }
}

private final class RegistrationFieldSubmission {
    let variable: TemporaryCString
    let values: [TemporaryCString]
    let valuesPointer: UnsafeMutablePointer<UnsafePointer<CChar>?>?
    var field: axc_registration_field_values_t

    init(variable: String, values: [String]) throws {
        self.variable = try TemporaryCString(variable)
        self.values = try values.map(TemporaryCString.init)
        if self.values.isEmpty {
            valuesPointer = nil
        } else {
            let pointer = UnsafeMutablePointer<UnsafePointer<CChar>?>.allocate(
                capacity: self.values.count
            )
            for (index, value) in self.values.enumerated() {
                pointer.advanced(by: index).initialize(to: value.constPointer)
            }
            valuesPointer = pointer
        }
        field = axc_registration_field_values_t()
        field.variable = self.variable.constPointer
        field.values = valuesPointer.map { UnsafePointer($0) }
        field.value_count = self.values.count
    }

    deinit {
        valuesPointer?.deinitialize(count: values.count)
        valuesPointer?.deallocate()
    }
}
