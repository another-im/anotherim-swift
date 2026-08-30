import AnotherXMPPC
import Foundation

enum XMPPSnapshotHint {
    case chats
    case roster
    case presence
    case nick(BareJID)
    case avatar(BareJID)
    case vCard(BareJID)
    case bookmarks
    case omemoDialog(BareJID)
    case omemoIdentities(BareJID)
    case registration
}

struct CopiedXMPPEvent: @unchecked Sendable {
    let event: XMPPEvent
    let operationResult: XMPPActionResult?
    let snapshotHints: [XMPPSnapshotHint]
}

final class XMPPEventPump: @unchecked Sendable {
    typealias Consumer = @Sendable (CopiedXMPPEvent) -> Void

    private let clientID: XMPPClientID
    private let client: OpaquePointer
    private let consumer: Consumer
    private let finished = DispatchSemaphore(value: 0)
    private let stateLock = NSLock()
    private var thread: Thread?
    private var didStart = false

    init(clientID: XMPPClientID, client: OpaquePointer, consumer: @escaping Consumer) {
        self.clientID = clientID
        self.client = client
        self.consumer = consumer
    }

    func start() {
        stateLock.lock()
        defer { stateLock.unlock() }
        guard !didStart else { return }
        didStart = true
        let thread = Thread { [weak self] in
            self?.run()
        }
        thread.name = "im.narayana.anotherim.xmpp-events-\(clientID.rawValue)"
        thread.qualityOfService = .userInitiated
        self.thread = thread
        thread.start()
    }

    func stop() {
        stateLock.lock()
        let shouldWait = didStart
        stateLock.unlock()
        guard shouldWait else { return }
        axc_client_interrupt_events(client)
        finished.wait()
        stateLock.lock()
        didStart = false
        thread = nil
        stateLock.unlock()
    }

    private func run() {
        defer { finished.signal() }
        while true {
            var rawEvent: OpaquePointer?
            let result = axc_client_wait_event(client, AXC_EVENT_WAIT_FOREVER, &rawEvent)
            if result == AXC_STATUS_INTERRUPTED || result == AXC_STATUS_CLOSED {
                return
            }
            guard result == AXC_STATUS_OK, let rawEvent else {
                consumer(CopiedXMPPEvent(
                    event: XMPPEvent(
                        clientID: clientID,
                        sequence: 0,
                        kind: .error(XMPPError.from(code: result))
                    ),
                    operationResult: nil,
                    snapshotHints: []
                ))
                continue
            }
            let copied = Self.copy(clientID: clientID, event: rawEvent)
            var ownedEvent: OpaquePointer? = rawEvent
            axc_client_event_free(&ownedEvent)
            consumer(copied)
        }
    }
}

private extension XMPPEventPump {
    // swiftlint:disable:next function_body_length cyclomatic_complexity
    static func copy(clientID: XMPPClientID, event: OpaquePointer) -> CopiedXMPPEvent {
        let type = axc_client_event_type(event)
        let sequence = axc_client_event_sequence(event)
        var kind: XMPPEventKind = .ignored(type: UInt32(type.rawValue))
        var operationResult: XMPPActionResult?
        var hints: [XMPPSnapshotHint] = []

        switch type {
        case AXC_EVENT_COMMAND_RESULT:
            if let result = axc_client_event_command_result(event) {
                operationResult = actionResult(
                    operationID: result.pointee.operation_id,
                    actionType: UInt32(result.pointee.operation.rawValue),
                    status: result.pointee.status,
                    messageIdentifier: commandMessageIdentifier(result.pointee)
                )
            }

        case AXC_EVENT_SESSION_READY:
            if let ready = axc_client_event_session_ready(event) {
                kind = .sessionReady(resumed: ready.pointee.resumed)
            }

        case AXC_EVENT_SESSION_CLOSED:
            if let closed = axc_client_event_session_closed(event) {
                let error = closed.pointee.status == AXC_STATUS_OK
                    ? nil
                    : XMPPError.from(code: closed.pointee.status)
                kind = .disconnected(error)
            }

        case AXC_EVENT_SESSION_ERROR:
            if let sessionError = axc_client_event_session_error(event) {
                let error = XMPPError.from(
                    code: sessionError.pointee.status,
                    stage: sessionError.pointee.stage,
                    detail: string(sessionError.pointee.detail)
                )
                kind = sessionError.pointee.stage == AXC_CLIENT_SESSION_STAGE_SASL
                    ? .saslFailed(error)
                    : .error(error)
            }

        case AXC_EVENT_CERTIFICATE_UNTRUSTED:
            if let certificate = axc_client_event_certificate_untrusted(event) {
                kind = .certificateChallenge(copyCertificate(certificate.pointee))
            }

        case AXC_EVENT_STANZA:
            break

        case AXC_EVENT_ROSTER_CHANGED, AXC_EVENT_ROSTER_READY:
            hints.append(.roster)

        case AXC_EVENT_PRESENCE_CHANGED:
            hints.append(.presence)

        case AXC_EVENT_MESSAGE_CHANGED:
            if
                let change = axc_client_event_message_changed(event),
                let copied = copyMessageChange(change.pointee)
            {
                kind = .messageChanged(copied)
                hints.append(.chats)
            }

        case AXC_EVENT_MESSAGE_SEMANTIC:
            if
                let semantic = axc_client_event_message_semantic(event),
                let copied = messageSemantic(semantic.pointee)
            {
                kind = .messageSemantic(copied)
            }

        case AXC_EVENT_CALL:
            if let call = axc_client_event_call(event) {
                kind = .call(copyCall(call.pointee))
            }

        case AXC_EVENT_CALL_RESULT:
            if let result = axc_client_event_call_result(event) {
                operationResult = callActionResult(result.pointee)
            }

        case AXC_EVENT_MESSAGE_PAGE_LOADED, AXC_EVENT_MESSAGE_DETAIL_LOADED:
            break

        case AXC_EVENT_ACCOUNT_RESULT:
            if let result = axc_client_event_account_result(event) {
                operationResult = actionResult(
                    operationID: result.pointee.operation_id,
                    actionType: UInt32(result.pointee.operation.rawValue),
                    status: result.pointee.status
                )
                hints.append(contentsOf: accountHints(result.pointee))
            }

        case AXC_EVENT_BOOKMARKS_CHANGED:
            hints.append(.bookmarks)

        case AXC_EVENT_PROFILE_CHANGED:
            if
                let change = axc_client_event_profile_changed(event),
                let jidValue = string(change.pointee.jid),
                let jid = try? BareJID(jidValue)
            {
                if change.pointee.kind == AXC_PROFILE_CHANGE_NICK {
                    hints.append(.nick(jid))
                } else {
                    hints.append(.avatar(jid))
                }
            }

        case AXC_EVENT_AVATAR_HTTP_REQUEST:
            if
                let request = axc_client_event_avatar_http_request(event),
                let jidValue = string(request.pointee.jid),
                let jid = try? BareJID(jidValue),
                let url = string(request.pointee.url)
            {
                kind = .avatarHTTPRequest(XMPPAvatarHTTPRequest(
                    requestID: request.pointee.request_id,
                    jid: jid,
                    url: url,
                    expectedByteCount: request.pointee.expected_bytes
                ))
            }

        case AXC_EVENT_REGISTRATION_CHANGED:
            hints.append(.registration)

        case AXC_EVENT_BLOCKING_CHANGED:
            kind = .blockingChanged

        case AXC_EVENT_SOFTWARE_VERSION_RESULT:
            if let result = axc_client_event_software_version_result(event) {
                kind = .softwareVersionResult(SoftwareVersionResult(
                    operationID: XMPPOperationID(rawValue: result.pointee.operation_id),
                    error: result.pointee.status == AXC_STATUS_OK
                        ? nil
                        : XMPPError.from(code: result.pointee.status),
                    jid: string(result.pointee.jid) ?? "",
                    name: string(result.pointee.name),
                    version: string(result.pointee.version),
                    os: string(result.pointee.os)
                ))
            }

        case AXC_EVENT_MESSAGE_RESULT:
            if let result = axc_client_event_message_result(event) {
                operationResult = actionResult(
                    operationID: result.pointee.operation_id,
                    actionType: UInt32(result.pointee.operation.rawValue),
                    status: result.pointee.status,
                    messageIdentifier: string(result.pointee.message_identifier)
                )
                if
                    result.pointee.operation == AXC_MESSAGE_CLEAR_HISTORY,
                    result.pointee.status == AXC_STATUS_OK
                {
                    kind = .messageHistoryCleared
                    hints.append(.chats)
                }
                if let jidValue = string(result.pointee.dialog_jid), let jid = try? BareJID(jidValue) {
                    hints.append(.omemoDialog(jid))
                }
            }

        case AXC_EVENT_UPLOAD_RESULT:
            if let result = axc_client_event_upload_result(event) {
                operationResult = actionResult(
                    operationID: result.pointee.operation_id,
                    actionType: UInt32(result.pointee.operation.rawValue),
                    status: result.pointee.status
                )
                if let slot = httpUploadSlot(result.pointee) {
                    kind = .httpUploadSlot(slot)
                }
            }

        case AXC_EVENT_OMEMO_RESULT:
            if let result = axc_client_event_omemo_result(event) {
                operationResult = actionResult(
                    operationID: result.pointee.operation_id,
                    actionType: UInt32(result.pointee.operation.rawValue),
                    status: result.pointee.status
                )
                if let jidValue = string(result.pointee.jid), let jid = try? BareJID(jidValue) {
                    hints.append(.omemoDialog(jid))
                    hints.append(.omemoIdentities(jid))
                    if result.pointee.operation == AXC_OMEMO_SYNC_PEER {
                        let sync = OMEMOSync(
                            operationID: XMPPOperationID(rawValue: result.pointee.operation_id),
                            jid: jid,
                            status: .discoveringDevices,
                            revision: 0
                        )
                        kind = result.pointee.status == AXC_STATUS_OK
                            ? .omemoSyncFinished(sync)
                            : .omemoSyncFailed(
                                sync: sync,
                                error: XMPPError.from(code: result.pointee.status)
                            )
                    }
                }
            }

        case AXC_EVENT_OMEMO_CHANGED:
            if
                let change = axc_client_event_omemo_changed(event),
                let jidValue = string(change.pointee.jid),
                let jid = try? BareJID(jidValue)
            {
                hints.append(.omemoDialog(jid))
                hints.append(.omemoIdentities(jid))
            }

        case AXC_EVENT_LIFECYCLE_CHANGED:
            if let lifecycle = axc_client_event_lifecycle_changed(event) {
                kind = .lifecycleChanged(connectionState(lifecycle.pointee))
                if lifecycle.pointee.omemo_self_ready {
                    hints.append(.chats)
                }
            }

        case AXC_EVENT_INITIAL_SYNC_COMPLETE:
            kind = .initialSyncComplete

        case AXC_EVENT_MESSAGE_ARCHIVE_RESULT:
            if let result = axc_client_event_message_archive_result(event) {
                let dialog = string(result.pointee.dialog_jid).flatMap { try? BareJID($0) }
                let reason: MessageSyncReason = dialog == nil ? .initial : .pagination
                let sync = MessageSync(
                    syncID: 0,
                    reason: reason,
                    dialogJID: dialog,
                    importedCount: result.pointee.imported_count,
                    complete: result.pointee.complete,
                    hasMoreBefore: result.pointee.has_more_before,
                    firstArchiveID: nil,
                    lastArchiveID: nil
                )
                kind = result.pointee.status == AXC_STATUS_OK
                    ? .messageSyncFinished(sync)
                    : .messageSyncFailed(
                        sync: sync,
                        error: XMPPError.from(code: result.pointee.status)
                    )
                hints.append(.chats)
            }

        default:
            break
        }

        return CopiedXMPPEvent(
            event: XMPPEvent(clientID: clientID, sequence: sequence, kind: kind),
            operationResult: operationResult,
            snapshotHints: hints
        )
    }

    static func actionResult(
        operationID: UInt64,
        actionType: UInt32,
        status: axc_status_t,
        messageIdentifier: String? = nil,
        sessionID: String? = nil
    ) -> XMPPActionResult {
        XMPPActionResult(
            operationID: XMPPOperationID(rawValue: operationID),
            actionType: actionType,
            status: status == AXC_STATUS_OK ? .completed : .failed,
            error: status == AXC_STATUS_OK
                ? nil
                : XMPPError.from(
                    code: status,
                    operationID: operationID,
                    actionType: actionType
                ),
            messageIdentifier: messageIdentifier,
            sessionID: sessionID
        )
    }

    static func commandMessageIdentifier(_ result: axc_client_command_result_t) -> String? {
        var copy = result.message_identifier
        let capacity = MemoryLayout.size(ofValue: copy)

        return withUnsafePointer(to: &copy) { pointer in
            pointer.withMemoryRebound(to: CChar.self, capacity: capacity) {
                let value = String(cString: $0)
                return value.isEmpty ? nil : value
            }
        }
    }

    static func accountHints(_ result: axc_account_result_t) -> [XMPPSnapshotHint] {
        switch result.operation {
        case AXC_ACCOUNT_ROSTER_REFRESH, AXC_ACCOUNT_ROSTER_SET, AXC_ACCOUNT_ROSTER_REMOVE:
            return [.roster]

        case AXC_ACCOUNT_PRESENCE_AVAILABLE,
             AXC_ACCOUNT_PRESENCE_UNAVAILABLE,
             AXC_ACCOUNT_PRESENCE_SUBSCRIBE,
             AXC_ACCOUNT_PRESENCE_APPROVE,
             AXC_ACCOUNT_PRESENCE_DENY,
             AXC_ACCOUNT_PRESENCE_UNSUBSCRIBE:
            return [.presence]

        case AXC_ACCOUNT_VCARD_GET, AXC_ACCOUNT_VCARD_SET:
            if let value = string(result.subject), let jid = try? BareJID(value) {
                return [.vCard(jid)]
            }
            return []

        case AXC_ACCOUNT_BOOKMARKS_REFRESH, AXC_ACCOUNT_BOOKMARK_SET, AXC_ACCOUNT_BOOKMARK_REMOVE:
            return [.bookmarks]

        case AXC_ACCOUNT_REGISTRATION_BEGIN,
             AXC_ACCOUNT_REGISTRATION_SELECT,
             AXC_ACCOUNT_REGISTRATION_SUBMIT,
             AXC_ACCOUNT_REGISTRATION_CANCEL,
             AXC_ACCOUNT_REGISTRATION_RETRY,
             AXC_ACCOUNT_REGISTRATION_CONTINUE:
            return [.registration]

        default:
            return []
        }
    }

    static func copyMessageChange(_ value: axc_message_change_t) -> MessageChange? {
        guard
            let localID = string(value.local_id),
            let dialogValue = string(value.dialog_jid),
            let dialogJID = try? BareJID(dialogValue)
        else {
            return nil
        }
        return MessageChange(
            type: MessageChangeType(value.kind),
            dialogJID: dialogJID,
            localID: localID,
            revision: 0
        )
    }

    static func copyCertificate(
        _ value: axc_client_certificate_untrusted_event_t
    ) -> CertificateChallenge {
        let fingerprint = value.has_fingerprint_sha256
            ? fingerprintHex(value.fingerprint_sha256)
            : ""
        return CertificateChallenge(
            id: value.challenge_id,
            domain: string(value.domain) ?? "",
            host: string(value.host) ?? "",
            port: value.port,
            tlsMode: value.tls_mode == AXC_CERTIFICATE_TLS_DIRECT ? .directTLS : .startTLS,
            verifyResult: Int32(value.verify_result),
            verifyError: string(value.verify_error),
            problems: certificateProblems(value.problems),
            subjectSummary: nil,
            issuerSummary: nil,
            serialHex: nil,
            notBefore: nil,
            notAfter: nil,
            fingerprintSHA256: fingerprint,
            subjectAlternativeNames: []
        )
    }

    static func fingerprintHex<T>(_ value: T) -> String {
        var copy = value
        return withUnsafeBytes(of: &copy) { bytes in
            bytes.prefix(Int(AXC_CERTIFICATE_FINGERPRINT_SHA256_SIZE))
                .map { String(format: "%02x", $0) }
                .joined()
        }
    }

    static func certificateProblems(_ rawValue: UInt32) -> [String] {
        var values: [String] = []
        let pairs: [(UInt32, String)] = [
            (UInt32(AXC_CERTIFICATE_PROBLEM_HOSTNAME_MISMATCH.rawValue), "hostname-mismatch"),
            (UInt32(AXC_CERTIFICATE_PROBLEM_EXPIRED.rawValue), "expired"),
            (UInt32(AXC_CERTIFICATE_PROBLEM_NOT_YET_VALID.rawValue), "not-yet-valid"),
            (UInt32(AXC_CERTIFICATE_PROBLEM_UNTRUSTED_ISSUER.rawValue), "untrusted-issuer"),
            (UInt32(AXC_CERTIFICATE_PROBLEM_REVOKED.rawValue), "revoked"),
            (UInt32(AXC_CERTIFICATE_PROBLEM_INVALID_PURPOSE.rawValue), "invalid-purpose"),
            (UInt32(AXC_CERTIFICATE_PROBLEM_WEAK_SIGNATURE.rawValue), "weak-signature"),
            (UInt32(AXC_CERTIFICATE_PROBLEM_WEAK_KEY.rawValue), "weak-key"),
            (UInt32(AXC_CERTIFICATE_PROBLEM_OTHER.rawValue), "other")
        ]
        for (mask, label) in pairs where rawValue & mask != 0 {
            values.append(label)
        }
        return values
    }

    static func connectionState(_ value: axc_client_lifecycle_snapshot_t) -> XMPPConnectionState {
        switch value.state {
        case AXC_CLIENT_STOPPED:
            return .stopped

        case AXC_CLIENT_CONNECTING:
            return .connecting

        case AXC_CLIENT_AUTHENTICATING:
            return .authenticating

        case AXC_CLIENT_SYNCHRONIZING:
            return .synchronizing

        case AXC_CLIENT_READY:
            return .ready

        case AXC_CLIENT_DISCONNECTING:
            return .disconnecting

        case AXC_CLIENT_SUSPENDED:
            return .suspended

        case AXC_CLIENT_RESUMING:
            return .connecting

        case AXC_CLIENT_RECONNECT_WAIT:
            return .reconnecting(
                attempt: value.reconnect_attempt,
                retryInMilliseconds: UInt32(clamping: value.reconnect_delay_ms)
            )

        case AXC_CLIENT_FAILED:
            return .failed(XMPPError.from(code: AXC_STATUS_INTERNAL))

        default:
            return .failed(XMPPError.from(code: AXC_STATUS_INTERNAL))
        }
    }

    static func callEventKind(_ value: axc_call_event_kind_t) -> XMPPCallEventKind {
        switch value {
        case AXC_CALL_EVENT_STATE_CHANGED: .stateChanged
        case AXC_CALL_EVENT_REMOTE_DESCRIPTION: .remoteDescription
        case AXC_CALL_EVENT_REMOTE_CANDIDATE: .remoteCandidate
        case AXC_CALL_EVENT_EXTERNAL_SERVICES: .externalServices
        default: .unknown
        }
    }

    static func callState(_ value: axc_call_state_t) -> XMPPCallState {
        switch value {
        case AXC_CALL_STATE_NONE: .none
        case AXC_CALL_STATE_OUTGOING_PROPOSED: .outgoingProposed
        case AXC_CALL_STATE_INCOMING_PROPOSED: .incomingProposed
        case AXC_CALL_STATE_RINGING: .ringing
        case AXC_CALL_STATE_PROCEEDED: .proceeded
        case AXC_CALL_STATE_NEGOTIATING: .negotiating
        case AXC_CALL_STATE_SIGNALING_ESTABLISHED: .signalingEstablished
        case AXC_CALL_STATE_TERMINATING: .terminating
        case AXC_CALL_STATE_ENDED: .ended
        default: .unknown
        }
    }

    static func callMediaState(_ value: axc_call_media_state_t) -> XMPPCallMediaState {
        switch value {
        case AXC_CALL_MEDIA_STATE_NEW: .new
        case AXC_CALL_MEDIA_STATE_CHECKING: .checking
        case AXC_CALL_MEDIA_STATE_CONNECTED: .connected
        case AXC_CALL_MEDIA_STATE_DISCONNECTED: .disconnected
        case AXC_CALL_MEDIA_STATE_FAILED: .failed
        case AXC_CALL_MEDIA_STATE_CLOSED: .closed
        default: .unknown
        }
    }

    static func callDescriptionType(_ value: axc_call_description_type_t) -> XMPPCallDescriptionType {
        switch value {
        case AXC_CALL_DESCRIPTION_OFFER: .offer
        case AXC_CALL_DESCRIPTION_ANSWER: .answer
        default: .unknown
        }
    }

    static func callReason(_ value: axc_call_reason_t) -> XMPPCallReason {
        switch value {
        case AXC_CALL_REASON_NONE: .none
        case AXC_CALL_REASON_SUCCESS: .success
        case AXC_CALL_REASON_BUSY: .busy
        case AXC_CALL_REASON_DECLINE: .decline
        case AXC_CALL_REASON_CANCEL: .cancel
        case AXC_CALL_REASON_CONNECTIVITY_ERROR: .connectivityError
        case AXC_CALL_REASON_FAILED_APPLICATION: .failedApplication
        case AXC_CALL_REASON_GENERAL_ERROR: .generalError
        case AXC_CALL_REASON_TIMEOUT: .timeout
        case AXC_CALL_REASON_UNSUPPORTED_APPLICATIONS: .unsupportedApplications
        default: .unknown
        }
    }

    static func callTransport(
        _ value: axc_call_external_service_transport_t
    ) -> XMPPCallExternalServiceTransport {
        switch value {
        case AXC_CALL_EXTERNAL_SERVICE_TRANSPORT_UDP: .udp
        case AXC_CALL_EXTERNAL_SERVICE_TRANSPORT_TCP: .tcp
        case AXC_CALL_EXTERNAL_SERVICE_TRANSPORT_UNSPECIFIED: .unspecified
        default: .unknown
        }
    }
}

extension XMPPEventPump {
    static func callActionResult(_ result: axc_call_result_t) -> XMPPActionResult {
        actionResult(
            operationID: result.operation_id,
            actionType: UInt32(result.operation.rawValue),
            status: result.status,
            sessionID: string(result.session_id)
        )
    }

    static func copyCall(_ value: axc_call_event_t) -> XMPPCallEvent {
        var services: [XMPPCallExternalService] = []
        if let pointer = value.services {
            services.reserveCapacity(value.service_count)
            for index in 0 ..< value.service_count {
                let service = pointer[index]
                services.append(XMPPCallExternalService(
                    type: service.type == AXC_CALL_EXTERNAL_SERVICE_TURN ? .turn : .stun,
                    transport: callTransport(service.transport),
                    host: string(service.host) ?? "",
                    port: service.port,
                    restricted: service.restricted,
                    expiresAt: service.expires_at > 0
                        ? Date(timeIntervalSince1970: TimeInterval(service.expires_at))
                        : nil,
                    username: string(service.username),
                    password: string(service.password)
                ))
            }
        }
        return XMPPCallEvent(
            kind: callEventKind(value.kind),
            state: callState(value.state),
            mediaState: callMediaState(value.media_state),
            descriptionType: callDescriptionType(value.description_type),
            reason: callReason(value.reason),
            media: XMPPCallMedia(rawValue: value.media_mask),
            sessionID: string(value.session_id),
            peerJID: string(value.peer_jid),
            selectedFullJID: string(value.selected_full_jid),
            selectedHere: value.selected_here,
            sdp: string(value.sdp),
            candidate: string(value.candidate),
            mid: string(value.mid),
            mLineIndex: value.mline_index,
            services: services
        )
    }
}
