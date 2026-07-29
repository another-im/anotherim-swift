import AnotherXMPPC
import Foundation

final class OwnedRegistrationSubmission: @unchecked Sendable {
    let pointer: OpaquePointer

    init(pointer: OpaquePointer) {
        self.pointer = pointer
    }

    deinit {
        axc_registration_submission_free(pointer)
    }
}

enum XMPPSnapshotHint {
    case chats
    case roster
    case presence
    case avatar(BareJID)
    case vCard(BareJID)
    case bookmarks
    case omemoDialog(BareJID)
    case omemoIdentities(BareJID)
}

struct CopiedXMPPEvent: @unchecked Sendable {
    let event: XMPPEvent
    let registrationSubmission: OwnedRegistrationSubmission?
    let snapshotHint: XMPPSnapshotHint?
}

// swiftlint:disable:next large_tuple
private typealias CopiedEventPayload = (
    kind: XMPPEventKind,
    registrationSubmission: OwnedRegistrationSubmission?,
    snapshotHint: XMPPSnapshotHint?
)

final class XMPPEventPump: @unchecked Sendable {
    typealias Consumer = @Sendable (CopiedXMPPEvent) -> Void

    private let runtime: OpaquePointer
    private let consumer: Consumer
    private let finished = DispatchSemaphore(value: 0)
    private let stateLock = NSLock()
    private var thread: Thread?
    private var didStart = false

    init(runtime: OpaquePointer, consumer: @escaping Consumer) {
        self.runtime = runtime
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
        thread.name = "im.narayana.anotherim.xmpp-events"
        self.thread = thread
        thread.start()
    }

    func stop() {
        stateLock.lock()
        let shouldWait = didStart
        stateLock.unlock()
        guard shouldWait else { return }

        _ = axc_runtime_stop(runtime)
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
            let result = axc_runtime_wait_event(runtime, AXC_RUNTIME_WAIT_FOREVER, &rawEvent)

            if result == AXC_ERROR_INTERRUPTED || result == AXC_ERROR_CLOSED {
                return
            }
            guard result == AXC_OK, let rawEvent else {
                consumer(CopiedXMPPEvent(
                    event: XMPPEvent(
                        clientID: XMPPClientID(rawValue: 0),
                        sequence: 0,
                        kind: .error(XMPPError.from(code: result))
                    ),
                    registrationSubmission: nil,
                    snapshotHint: nil
                ))
                continue
            }

            let copied = Self.copy(event: rawEvent)
            axc_event_free(rawEvent)
            consumer(copied)
        }
    }
}

private extension XMPPEventPump {
    static func copy(event: OpaquePointer) -> CopiedXMPPEvent {
        let payload = copyPayload(
            event: event,
            error: eventError(event)
        )

        return CopiedXMPPEvent(
            event: XMPPEvent(
                clientID: XMPPClientID(rawValue: axc_event_client_id(event)),
                sequence: axc_event_sequence(event),
                kind: payload.kind
            ),
            registrationSubmission: payload.registrationSubmission,
            snapshotHint: payload.snapshotHint
        )
    }

    static func copyPayload(event: OpaquePointer, error: XMPPError) -> CopiedEventPayload {
        if let payload = copyRuntimeEvent(event: event, error: error)
            ?? copyHandshakeEvent(event: event, error: error)
            ?? copyReadyEvent(event: event)
            ?? copyPresenceEvent(event: event)
            ?? copyProfileMetadataEvent(event: event)
        {
            return payload
        }

        if let payload = copyMessageChangeEvent(event: event)
            ?? copyMessageDetailEvent(event: event)
            ?? copyMessageSyncEvent(event: event, error: error)
            ?? copyHTTPUploadEvent(event: event)
            ?? copyCallEvent(event: event)
            ?? copyOMEMOStateEvent(event: event)
            ?? copyOMEMOSyncEvent(event: event, error: error)
        {
            return payload
        }

        return copyRegistrationEvent(event: event, error: error)
            ?? copyActionResultEvent(event: event, error: error)
            ?? copyLifecycleEvent(event: event, error: error)
            ?? ignoredPayload(event: event)
    }

    static func copyRuntimeEvent(event: OpaquePointer, error: XMPPError) -> CopiedEventPayload? {
        switch axc_event_type(event) {
        case AXC_EVENT_STARTED:
            return payload(.started)

        case AXC_EVENT_STOPPED:
            return payload(.stopped)

        case AXC_EVENT_ERROR:
            return payload(.error(error))

        case AXC_EVENT_DISCONNECTED:
            return payload(
                .disconnected(error.code == 0 ? nil : error)
            )

        case AXC_EVENT_CERTIFICATE_CHALLENGE:
            guard let challenge = axc_event_certificate_challenge(event) else {
                return ignoredPayload(event: event)
            }
            return payload(
                .certificateChallenge(copyCertificate(challenge))
            )

        default:
            return nil
        }
    }

    static func copyHandshakeEvent(event: OpaquePointer, error: XMPPError) -> CopiedEventPayload? {
        switch axc_event_type(event) {
        case AXC_EVENT_TLS_CONNECTED:
            return payload(.tlsConnected)

        case AXC_EVENT_SASL_SUCCESS:
            return payload(.saslSucceeded)

        case AXC_EVENT_SASL_FAILED:
            return payload(.saslFailed(error))

        case AXC_EVENT_BOUND:
            return payload(.bound)

        case AXC_EVENT_SM_ENABLED:
            return payload(.streamManagementEnabled)

        case AXC_EVENT_SM_FAILED:
            return payload(.streamManagementFailed(error))

        case AXC_EVENT_SM_RESUMED:
            return payload(.streamManagementResumed)

        case AXC_EVENT_SM_RESUME_FAILED:
            return payload(.streamManagementResumeFailed(error))

        default:
            return nil
        }
    }

    static func copyReadyEvent(event: OpaquePointer) -> CopiedEventPayload? {
        switch axc_event_type(event) {
        case AXC_EVENT_SESSION_READY:
            return payload(.sessionReady)

        case AXC_EVENT_MAM_INITIAL_READY:
            return payload(.mamInitialReady)

        case AXC_EVENT_INITIAL_SYNC_COMPLETE:
            return payload(.initialSyncComplete)

        default:
            return nil
        }
    }

    static func copyPresenceEvent(event: OpaquePointer) -> CopiedEventPayload? {
        switch axc_event_type(event) {
        case AXC_EVENT_ROSTER_READY, AXC_EVENT_ROSTER_CHANGED:
            return ignoredPayload(event: event, snapshotHint: .roster)

        case AXC_EVENT_PRESENCE_CHANGED:
            return ignoredPayload(event: event, snapshotHint: .presence)

        case AXC_EVENT_SUBSCRIPTION_REQUEST, AXC_EVENT_SUBSCRIPTION_APPROVED, AXC_EVENT_SUBSCRIPTION_REMOVED:
            return copySubscriptionEvent(event: event)

        default:
            return nil
        }
    }

    static func copyProfileMetadataEvent(event: OpaquePointer) -> CopiedEventPayload? {
        switch axc_event_type(event) {
        case AXC_EVENT_NICK_CHANGED:
            guard
                let nick = axc_event_nick(event),
                let copiedNick = copyNick(nick.pointee)
            else {
                return ignoredPayload(event: event)
            }
            return payload(.nickChanged(copiedNick))

        case AXC_EVENT_AVATAR_CHANGED:
            guard
                let avatar = axc_event_avatar(event),
                let jid = copyBareJID(avatar.pointee.jid)
            else {
                return ignoredPayload(event: event)
            }
            return ignoredPayload(event: event, snapshotHint: .avatar(jid))

        case AXC_EVENT_VCARD_CHANGED:
            guard
                let vCard = axc_event_vcard(event),
                let jid = copyBareJID(vCard.pointee.jid)
            else {
                return ignoredPayload(event: event)
            }
            return ignoredPayload(event: event, snapshotHint: .vCard(jid))

        case AXC_EVENT_BOOKMARK_CHANGED:
            return ignoredPayload(event: event, snapshotHint: .bookmarks)

        default:
            return nil
        }
    }

    static func copySubscriptionEvent(event: OpaquePointer) -> CopiedEventPayload? {
        guard
            let presence = axc_event_presence(event),
            let jid = copyBareJID(presence.pointee.jid)
        else {
            return ignoredPayload(event: event)
        }

        let kind: XMPPEventKind
        switch axc_event_type(event) {
        case AXC_EVENT_SUBSCRIPTION_REQUEST:
            kind = .subscriptionRequest(jid)

        case AXC_EVENT_SUBSCRIPTION_APPROVED:
            kind = .subscriptionApproved(jid)

        case AXC_EVENT_SUBSCRIPTION_REMOVED:
            kind = .subscriptionRemoved(jid)

        default:
            return nil
        }

        return payload(
            kind,
            snapshotHint: .presence
        )
    }

    static func copyMessageChangeEvent(event: OpaquePointer) -> CopiedEventPayload? {
        switch axc_event_type(event) {
        case AXC_EVENT_MESSAGE_RECEIVED, AXC_EVENT_MESSAGE_UPDATED, AXC_EVENT_MESSAGE_INSERTED:
            guard
                let message = axc_event_message(event),
                let copiedMessage = copyMessageChange(message.pointee)
            else {
                return ignoredPayload(event: event)
            }
            return payload(
                .messageChanged(copiedMessage),
                snapshotHint: .chats
            )

        case AXC_EVENT_MESSAGE_PAGE_LOADED:
            guard
                let page = axc_event_message_page(event),
                let copiedPage = copyMessagePage(page)
            else {
                return ignoredPayload(event: event)
            }
            return payload(.messagePageLoaded(copiedPage))

        default:
            return nil
        }
    }

    static func copyMessageDetailEvent(event: OpaquePointer) -> CopiedEventPayload? {
        switch axc_event_type(event) {
        case AXC_EVENT_MESSAGE_DETAIL_LOADED:
            guard
                let detail = axc_event_message_detail(event),
                let copiedDetail = copyMessageDetail(detail)
            else {
                return ignoredPayload(event: event)
            }
            return payload(.messageDetailLoaded(copiedDetail))

        case AXC_EVENT_MESSAGE_SEMANTIC:
            guard
                let semantic = axc_event_message_semantic(event),
                let copiedSemantic = copyMessageSemantic(semantic.pointee)
            else {
                return ignoredPayload(event: event)
            }
            return payload(.messageSemantic(copiedSemantic))

        default:
            return nil
        }
    }

    static func copyMessageSyncEvent(event: OpaquePointer, error: XMPPError) -> CopiedEventPayload? {
        switch axc_event_type(event) {
        case AXC_EVENT_MESSAGE_SYNC_STARTED:
            guard let sync = axc_event_message_sync(event) else {
                return ignoredPayload(event: event)
            }
            return payload(
                .messageSyncStarted(copyMessageSync(sync.pointee))
            )

        case AXC_EVENT_MESSAGE_SYNC_FINISHED:
            guard let sync = axc_event_message_sync(event) else {
                return ignoredPayload(event: event)
            }
            return payload(
                .messageSyncFinished(copyMessageSync(sync.pointee)),
                snapshotHint: .chats
            )

        case AXC_EVENT_MESSAGE_SYNC_FAILED:
            let sync = axc_event_message_sync(event).map {
                copyMessageSync($0.pointee)
            }
            return payload(
                .messageSyncFailed(sync: sync, error: error),
                snapshotHint: .chats
            )

        default:
            return nil
        }
    }

    static func copyHTTPUploadEvent(event: OpaquePointer) -> CopiedEventPayload? {
        guard axc_event_type(event) == AXC_EVENT_HTTP_UPLOAD_SLOT else { return nil }
        guard
            let slot = axc_event_http_upload_slot(event),
            let copied = httpUploadSlot(slot.pointee)
        else {
            return ignoredPayload(event: event)
        }
        return payload(.httpUploadSlot(copied))
    }

    static func copyCallEvent(event: OpaquePointer) -> CopiedEventPayload? {
        guard axc_event_type(event) == AXC_EVENT_CALL else { return nil }
        guard let value = axc_event_call(event) else {
            return ignoredPayload(event: event)
        }

        let call = value.pointee
        var services: [XMPPCallExternalService] = []
        services.reserveCapacity(call.service_count)
        if let values = call.services {
            for index in 0 ..< call.service_count {
                let service = values[index]
                guard let host = string(service.host), !host.isEmpty else { continue }
                services.append(XMPPCallExternalService(
                    type: copyCallServiceType(service.type),
                    transport: copyCallServiceTransport(service.transport),
                    host: host,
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

        return payload(.call(XMPPCallEvent(
            kind: copyCallEventKind(call.kind),
            state: copyCallState(call.state),
            mediaState: copyCallMediaState(call.media_state),
            descriptionType: copyCallDescriptionType(call.description_type),
            reason: copyCallReason(call.reason),
            media: XMPPCallMedia(rawValue: call.media_mask),
            operationID: call.operation_id == 0
                ? nil
                : XMPPOperationID(rawValue: call.operation_id),
            sessionID: string(call.session_id),
            peerJID: string(call.peer_jid),
            selectedFullJID: string(call.selected_full_jid),
            sdp: string(call.sdp),
            candidate: string(call.candidate),
            mid: string(call.mid),
            mLineIndex: call.mline_index,
            services: services
        )))
    }

    static func copyOMEMOStateEvent(event: OpaquePointer) -> CopiedEventPayload? {
        switch axc_event_type(event) {
        case AXC_EVENT_OMEMO_SELF_READY:
            return payload(.omemoSelfReady)

        case AXC_EVENT_OMEMO_IDENTITY_CHANGED:
            guard
                let identity = axc_event_omemo_identity(event),
                let copiedIdentity = copyOMEMOIdentityChange(identity.pointee)
            else {
                return ignoredPayload(event: event)
            }
            return payload(
                .omemoIdentityChanged(copiedIdentity),
                snapshotHint: .omemoIdentities(copiedIdentity.identity.jid)
            )

        case AXC_EVENT_OMEMO_DIALOG_CHANGED:
            guard let dialog = axc_event_omemo_dialog(event) else {
                return ignoredPayload(event: event)
            }
            guard let jid = copyBareJID(dialog.pointee.jid) else {
                return payload(.omemoDialogsInvalidated)
            }
            return ignoredPayload(
                event: event,
                snapshotHint: .omemoDialog(jid)
            )

        default:
            return nil
        }
    }

    static func copyOMEMOSyncEvent(event: OpaquePointer, error: XMPPError) -> CopiedEventPayload? {
        switch axc_event_type(event) {
        case AXC_EVENT_OMEMO_SYNC_STARTED:
            guard
                let sync = axc_event_omemo_sync(event),
                let copiedSync = copyOMEMOSync(sync.pointee)
            else {
                return ignoredPayload(event: event)
            }
            return payload(.omemoSyncStarted(copiedSync))

        case AXC_EVENT_OMEMO_SYNC_FINISHED:
            guard
                let sync = axc_event_omemo_sync(event),
                let copiedSync = copyOMEMOSync(sync.pointee)
            else {
                return ignoredPayload(event: event)
            }
            return payload(
                .omemoSyncFinished(copiedSync),
                snapshotHint: .omemoDialog(copiedSync.jid)
            )

        case AXC_EVENT_OMEMO_SYNC_FAILED:
            let sync = axc_event_omemo_sync(event).flatMap {
                copyOMEMOSync($0.pointee)
            }
            let syncError = error.code == AXC_OK.rawValue
                ? XMPPError.from(code: AXC_ERROR_INTERNAL)
                : error
            return payload(
                .omemoSyncFailed(sync: sync, error: syncError)
            )

        default:
            return nil
        }
    }

    static func copyRegistrationEvent(event: OpaquePointer, error: XMPPError) -> CopiedEventPayload? {
        switch axc_event_type(event) {
        case AXC_EVENT_REGISTRATION_CHALLENGE:
            guard
                let registration = axc_event_registration(event),
                let challenge = registration.pointee.challenge
            else {
                return ignoredPayload(event: event)
            }
            let submission = axc_registration_submission_new(challenge).map {
                OwnedRegistrationSubmission(pointer: $0)
            }
            return payload(
                .registrationChallenge(copyRegistration(challenge)),
                registrationSubmission: submission
            )

        case AXC_EVENT_REGISTRATION_SUCCEEDED:
            guard let registration = axc_event_registration(event) else {
                return ignoredPayload(event: event)
            }
            return payload(
                .registrationSucceeded(
                    copyRegistrationSuccess(registration.pointee.success)
                )
            )

        case AXC_EVENT_REGISTRATION_FAILED:
            return payload(.registrationFailed(error))

        default:
            return nil
        }
    }

    static func copyActionResultEvent(event: OpaquePointer, error: XMPPError) -> CopiedEventPayload? {
        guard axc_event_type(event) == AXC_EVENT_ACTION_RESULT else {
            return nil
        }
        guard let result = axc_event_action_result(event) else {
            return ignoredPayload(event: event)
        }
        return payload(
            .actionResult(
                copyActionResult(result.pointee, eventError: error)
            )
        )
    }

    static func copyLifecycleEvent(event: OpaquePointer, error: XMPPError) -> CopiedEventPayload? {
        guard axc_event_type(event) == AXC_EVENT_LIFECYCLE_CHANGED else {
            return nil
        }
        guard let lifecycle = axc_event_lifecycle(event) else {
            return ignoredPayload(event: event)
        }
        return payload(
            .lifecycleChanged(
                copyLifecycle(lifecycle.pointee, error: error)
            )
        )
    }

    static func payload(
        _ kind: XMPPEventKind,
        registrationSubmission: OwnedRegistrationSubmission? = nil,
        snapshotHint: XMPPSnapshotHint? = nil
    ) -> CopiedEventPayload {
        (kind, registrationSubmission, snapshotHint)
    }

    static func ignoredPayload(event: OpaquePointer, snapshotHint: XMPPSnapshotHint? = nil) -> CopiedEventPayload {
        payload(
            .ignored(type: axc_event_type(event).rawValue),
            snapshotHint: snapshotHint
        )
    }

    static func eventError(_ event: OpaquePointer) -> XMPPError {
        XMPPError.from(
            code: axc_event_error(event),
            info: axc_event_error_info(event)
        )
    }

    static func copyBareJID(_ pointer: UnsafePointer<CChar>?) -> BareJID? {
        guard let value = string(pointer) else { return nil }
        return try? BareJID(value)
    }

    static func copyMessageChange(_ value: axc_message_event_t) -> MessageChange? {
        guard
            let dialogValue = string(value.dialog_jid),
            let dialogJID = try? BareJID(dialogValue),
            let localID = string(value.local_id)
        else {
            return nil
        }

        return MessageChange(
            type: MessageChangeType(value.change_type),
            dialogJID: dialogJID,
            localID: localID,
            revision: value.revision
        )
    }

    static func copyMessagePage(_ page: OpaquePointer) -> MessagePage? {
        guard
            let dialogValue = string(axc_message_page_dialog_jid(page)),
            let dialogJID = try? BareJID(dialogValue)
        else {
            return nil
        }

        var items: [MessageSnapshot] = []
        items.reserveCapacity(axc_message_page_count(page))
        for index in 0 ..< axc_message_page_count(page) {
            guard
                let item = axc_message_page_item_at(page, index),
                let snapshot = messageSnapshot(item.pointee)
            else {
                continue
            }
            items.append(snapshot)
        }

        let beforeTimestamp = axc_message_page_before_timestamp(page)
        let beforeArchiveSequence = axc_message_page_before_archive_sequence(page)
        let beforeLocalID = string(axc_message_page_before_local_id(page)) ?? ""
        let cursor = beforeTimestamp > 0 && !beforeLocalID.isEmpty
            ? MessageCursor(
                timestamp: beforeTimestamp,
                archiveSequence: beforeArchiveSequence,
                localID: beforeLocalID
            )
            : nil

        return MessagePage(
            operationID: XMPPOperationID(rawValue: axc_message_page_operation_id(page)),
            dialogJID: dialogJID,
            items: items,
            hasMore: axc_message_page_has_more(page),
            before: cursor
        )
    }

    static func copyMessageDetail(_ detail: OpaquePointer) -> MessageDetail? {
        guard
            let item = axc_message_detail_item(detail),
            let message = messageSnapshot(item.pointee)
        else {
            return nil
        }
        return MessageDetail(
            operationID: XMPPOperationID(rawValue: axc_message_detail_operation_id(detail)),
            message: message
        )
    }

    static func copyMessageSemantic(_ value: axc_message_semantic_event_t) -> MessageSemantic? {
        guard
            let dialogValue = string(value.dialog_jid),
            let dialogJID = try? BareJID(dialogValue)
        else {
            return nil
        }

        return MessageSemantic(
            kind: MessageSemanticKind(value.kind),
            source: MessageSource(value.source),
            direction: MessageDirection(value.direction),
            dialogJID: dialogJID,
            fromJID: string(value.from_jid) ?? "",
            toJID: string(value.to_jid) ?? "",
            stanzaID: string(value.stanza_id),
            targetID: string(value.target_id),
            serverTimestamp: value.server_timestamp
        )
    }

    static func copyMessageSync(_ value: axc_message_sync_event_t) -> MessageSync {
        MessageSync(
            syncID: value.sync_id,
            reason: MessageSyncReason(value.reason),
            dialogJID: string(value.dialog_jid).flatMap { try? BareJID($0) },
            importedCount: value.imported_count,
            complete: value.complete,
            firstArchiveID: string(value.first_archive_id),
            lastArchiveID: string(value.last_archive_id)
        )
    }

    static func copyOMEMOIdentityChange(_ value: axc_omemo_identity_event_t) -> OMEMOIdentityChange? {
        guard let identity = copyOMEMOIdentity(value.identity) else { return nil }
        return OMEMOIdentityChange(
            type: OMEMOIdentityChangeType(value.change_type),
            identity: identity
        )
    }

    static func copyOMEMOIdentity(_ source: axc_omemo_identity_item_t) -> OMEMOIdentitySnapshot? {
        let value = source
        var vJid = source.jid
        var vFpg = source.fingerprint
        let jidValue = withUnsafePointer(to: &vJid) { pointer in
            pointer.withMemoryRebound(to: CChar.self, capacity: MemoryLayout.size(ofValue: value.jid)) {
                String(cString: $0)
            }
        }
        let fingerprint = withUnsafePointer(to: &vFpg) { pointer in
            pointer.withMemoryRebound(to: CChar.self, capacity: MemoryLayout.size(ofValue: value.fingerprint)) {
                String(cString: $0)
            }
        }
        guard let jid = try? BareJID(jidValue) else { return nil }
        return OMEMOIdentitySnapshot(
            jid: jid,
            protocol: OMEMOProtocol(value.protocol),
            deviceID: value.device_id,
            trust: OMEMOTrust(value.trust),
            fingerprint: fingerprint
        )
    }

    static func copyOMEMOSync(_ value: axc_omemo_sync_event_t) -> OMEMOSync? {
        guard
            let jidValue = string(value.jid),
            let jid = try? BareJID(jidValue)
        else {
            return nil
        }
        return OMEMOSync(
            operationID: XMPPOperationID(rawValue: value.operation_id),
            jid: jid,
            status: OMEMODialogStatus(value.status),
            revision: value.revision
        )
    }

    static func copyNick(_ value: axc_nick_event_t) -> NickSnapshot? {
        var value = value
        var vJid = value.jid
        let jid = withUnsafePointer(to: &vJid) { pointer in
            pointer.withMemoryRebound(to: CChar.self, capacity: MemoryLayout.size(ofValue: value.jid)) {
                String(cString: $0)
            }
        }
        guard let bareJID = try? BareJID(jid) else { return nil }

        let nick = value.has_nick
            ? withUnsafePointer(to: &value.nick) { pointer in
                pointer.withMemoryRebound(to: CChar.self, capacity: Int(AXC_NICK_MAX + 1)) {
                    String(cString: $0)
                }
            }
            : nil
        return NickSnapshot(jid: bareJID, value: nick)
    }

    static func copyRegistrationSuccess(_ success: axc_registration_success_t) -> RegistrationSuccess {
        var success = success
        let jid = success.has_jid
            ? withUnsafePointer(to: &success.jid) { pointer in
                pointer.withMemoryRebound(to: CChar.self, capacity: Int(AXC_REGISTRATION_JID_MAX + 1)) {
                    String(cString: $0)
                }
            }
            : nil
        let username = success.has_username
            ? withUnsafePointer(to: &success.username) { pointer in
                pointer.withMemoryRebound(to: CChar.self, capacity: Int(AXC_REGISTRATION_USERNAME_MAX + 1)) {
                    String(cString: $0)
                }
            }
            : nil
        return RegistrationSuccess(jid: jid, username: username)
    }

    static func copyCallEventKind(_ value: axc_call_event_kind_t) -> XMPPCallEventKind {
        switch value {
        case AXC_CALL_EVENT_STATE_CHANGED:
            .stateChanged
        case AXC_CALL_EVENT_REMOTE_DESCRIPTION:
            .remoteDescription
        case AXC_CALL_EVENT_REMOTE_CANDIDATE:
            .remoteCandidate
        case AXC_CALL_EVENT_EXTERNAL_SERVICES:
            .externalServices
        default:
            .unknown
        }
    }

    static func copyCallDescriptionType(_ value: axc_call_description_type_t) -> XMPPCallDescriptionType {
        switch value {
        case AXC_CALL_DESCRIPTION_OFFER:
            .offer
        case AXC_CALL_DESCRIPTION_ANSWER:
            .answer
        default:
            .unknown
        }
    }

    static func copyCallState(_ value: axc_call_state_t) -> XMPPCallState {
        switch value {
        case AXC_CALL_STATE_NONE:
            .none
        case AXC_CALL_STATE_OUTGOING_PROPOSED:
            .outgoingProposed
        case AXC_CALL_STATE_INCOMING_PROPOSED:
            .incomingProposed
        case AXC_CALL_STATE_RINGING:
            .ringing
        case AXC_CALL_STATE_PROCEEDED:
            .proceeded
        case AXC_CALL_STATE_NEGOTIATING:
            .negotiating
        case AXC_CALL_STATE_SIGNALING_ESTABLISHED:
            .signalingEstablished
        case AXC_CALL_STATE_TERMINATING:
            .terminating
        case AXC_CALL_STATE_ENDED:
            .ended
        default:
            .unknown
        }
    }

    static func copyCallMediaState(_ value: axc_call_media_state_t) -> XMPPCallMediaState {
        switch value {
        case AXC_CALL_MEDIA_STATE_NEW:
            .new
        case AXC_CALL_MEDIA_STATE_CHECKING:
            .checking
        case AXC_CALL_MEDIA_STATE_CONNECTED:
            .connected
        case AXC_CALL_MEDIA_STATE_DISCONNECTED:
            .disconnected
        case AXC_CALL_MEDIA_STATE_FAILED:
            .failed
        case AXC_CALL_MEDIA_STATE_CLOSED:
            .closed
        default:
            .unknown
        }
    }

    static func copyCallReason(_ value: axc_call_reason_t) -> XMPPCallReason {
        switch value {
        case AXC_CALL_REASON_NONE:
            .none
        case AXC_CALL_REASON_SUCCESS:
            .success
        case AXC_CALL_REASON_BUSY:
            .busy
        case AXC_CALL_REASON_DECLINE:
            .decline
        case AXC_CALL_REASON_CANCEL:
            .cancel
        case AXC_CALL_REASON_CONNECTIVITY_ERROR:
            .connectivityError
        case AXC_CALL_REASON_FAILED_APPLICATION:
            .failedApplication
        case AXC_CALL_REASON_GENERAL_ERROR:
            .generalError
        case AXC_CALL_REASON_TIMEOUT:
            .timeout
        case AXC_CALL_REASON_UNSUPPORTED_APPLICATIONS:
            .unsupportedApplications
        default:
            .unknown
        }
    }

    static func copyCallServiceType(_ value: axc_call_external_service_type_t) -> XMPPCallExternalServiceType {
        switch value {
        case AXC_CALL_EXTERNAL_SERVICE_STUN:
            .stun
        case AXC_CALL_EXTERNAL_SERVICE_TURN:
            .turn
        default:
            .unknown
        }
    }

    static func copyCallServiceTransport(
        _ value: axc_call_external_service_transport_t
    ) -> XMPPCallExternalServiceTransport {
        switch value {
        case AXC_CALL_EXTERNAL_SERVICE_TRANSPORT_UNSPECIFIED:
            .unspecified
        case AXC_CALL_EXTERNAL_SERVICE_TRANSPORT_UDP:
            .udp
        case AXC_CALL_EXTERNAL_SERVICE_TRANSPORT_TCP:
            .tcp
        default:
            .unknown
        }
    }

    static func copyActionResult(_ result: axc_action_result_t, eventError: XMPPError) -> XMPPActionResult {
        let status: XMPPActionResult.Status
        if result.status == AXC_ACTION_STATUS_ACCEPTED {
            status = .accepted
        } else if result.status == AXC_ACTION_STATUS_COMPLETED {
            status = .completed
        } else if result.status == AXC_ACTION_STATUS_FAILED {
            status = .failed
        } else if result.status == AXC_ACTION_STATUS_CANCELLED {
            status = .cancelled
        } else {
            status = .unknown
        }

        return XMPPActionResult(
            operationID: XMPPOperationID(rawValue: result.operation_id),
            actionType: result.action_type.rawValue,
            status: status,
            error: result.error == AXC_OK
                ? nil
                : actionError(result.error, eventError: eventError)
        )
    }

    static func actionError(_ code: axc_error_t, eventError: XMPPError) -> XMPPError {
        guard eventError.code == 0 else { return eventError }
        return XMPPError.from(code: code)
    }

    static func copyLifecycle(_ lifecycle: axc_lifecycle_event_t, error: XMPPError) -> XMPPConnectionState {
        if lifecycle.state == AXC_CLIENT_LIFECYCLE_STOPPED {
            return .stopped
        }
        if lifecycle.state == AXC_CLIENT_LIFECYCLE_SUSPENDED {
            return .suspended
        }
        if lifecycle.reconnect_attempt > 0 {
            return .reconnecting(
                attempt: lifecycle.reconnect_attempt,
                retryInMilliseconds: lifecycle.retry_in_ms
            )
        }
        if error.code != 0 {
            return .failed(error)
        }
        return .connecting
    }

    static func copyCertificate(_ challenge: OpaquePointer) -> CertificateChallenge {
        var fingerprint = [UInt8](repeating: 0, count: Int(AXC_CERTIFICATE_FINGERPRINT_SHA256_SIZE))
        let hasFingerprint = fingerprint.withUnsafeMutableBufferPointer { buffer in
            axc_certificate_challenge_fingerprint_sha256(challenge, buffer.baseAddress)
        }
        let fingerprintText = hasFingerprint
            ? fingerprint.map { String(format: "%02X", $0) }.joined(separator: ":")
            : ""

        let mask = axc_certificate_challenge_problems(challenge)
        var problems: [String] = []
        appendProblem(mask, AXC_CERTIFICATE_PROBLEM_HOSTNAME_MISMATCH, "hostname-mismatch", to: &problems)
        appendProblem(mask, AXC_CERTIFICATE_PROBLEM_EXPIRED, "expired", to: &problems)
        appendProblem(mask, AXC_CERTIFICATE_PROBLEM_NOT_YET_VALID, "not-yet-valid", to: &problems)
        appendProblem(mask, AXC_CERTIFICATE_PROBLEM_UNTRUSTED_ISSUER, "untrusted-issuer", to: &problems)
        appendProblem(mask, AXC_CERTIFICATE_PROBLEM_REVOKED, "revoked", to: &problems)
        appendProblem(mask, AXC_CERTIFICATE_PROBLEM_INVALID_PURPOSE, "invalid-purpose", to: &problems)
        appendProblem(mask, AXC_CERTIFICATE_PROBLEM_WEAK_SIGNATURE, "weak-signature", to: &problems)
        appendProblem(mask, AXC_CERTIFICATE_PROBLEM_WEAK_KEY, "weak-key", to: &problems)
        appendProblem(mask, AXC_CERTIFICATE_PROBLEM_OTHER, "other", to: &problems)

        var alternativeNames: [String] = []
        for index in 0 ..< axc_certificate_challenge_subject_alt_name_count(challenge) {
            if let value = string(axc_certificate_challenge_subject_alt_name(challenge, index)) {
                alternativeNames.append(value)
            }
        }

        let tlsMode: CertificateChallenge.TLSMode = axc_certificate_challenge_tls_mode(challenge) == AXC_CERTIFICATE_TLS_DIRECT
            ? .directTLS
            : .startTLS

        return CertificateChallenge(
            id: axc_certificate_challenge_id(challenge),
            domain: string(axc_certificate_challenge_domain(challenge)) ?? "",
            host: string(axc_certificate_challenge_host(challenge)) ?? "",
            port: axc_certificate_challenge_port(challenge),
            tlsMode: tlsMode,
            verifyResult: Int32(axc_certificate_challenge_verify_result(challenge)),
            verifyError: string(axc_certificate_challenge_verify_error(challenge)),
            problems: problems,
            subjectSummary: string(axc_certificate_challenge_subject(challenge)),
            issuerSummary: string(axc_certificate_challenge_issuer(challenge)),
            serialHex: string(axc_certificate_challenge_serial_hex(challenge)),
            notBefore: string(axc_certificate_challenge_not_before(challenge)),
            notAfter: string(axc_certificate_challenge_not_after(challenge)),
            fingerprintSHA256: fingerprintText,
            subjectAlternativeNames: alternativeNames
        )
    }

    static func appendProblem(_ mask: UInt32, _ problem: axc_certificate_problem_t, _ label: String, to problems: inout [String]) {
        if mask & problem.rawValue != 0 {
            problems.append(label)
        }
    }

    static func copyRegistration(_ challenge: OpaquePointer) -> RegistrationChallenge {
        let kind: RegistrationChallenge.Kind
        let rawKind = axc_registration_challenge_kind(challenge)
        if rawKind == AXC_REGISTRATION_CHALLENGE_FORM {
            kind = .form
        } else if rawKind == AXC_REGISTRATION_CHALLENGE_OOB {
            kind = .outOfBand
        } else {
            kind = .unknown
        }

        var fields: [RegistrationField] = []
        for index in 0 ..< axc_registration_challenge_field_count(challenge) {
            guard let field = axc_registration_challenge_field(challenge, index) else { continue }
            var values: [String] = []
            for valueIndex in 0 ..< axc_registration_field_value_count(field) {
                if let value = string(axc_registration_field_value(field, valueIndex)) {
                    values.append(value)
                }
            }

            var mediaItems: [RegistrationMedia] = []
            for mediaIndex in 0 ..< axc_registration_field_media_count(field) {
                guard let media = axc_registration_field_media(field, mediaIndex) else { continue }
                for uriIndex in 0 ..< axc_registration_media_uri_count(media) {
                    guard let uri = axc_registration_media_uri(media, uriIndex) else { continue }
                    let length = axc_registration_media_uri_data_length(uri)
                    let data = axc_registration_media_uri_data(uri).map { Data(bytes: $0, count: length) }
                    mediaItems.append(RegistrationMedia(
                        mimeType: string(axc_registration_media_uri_mime(uri)) ?? "application/octet-stream",
                        uri: string(axc_registration_media_uri_value(uri)) ?? "",
                        data: data
                    ))
                }
            }

            fields.append(RegistrationField(
                variable: string(axc_registration_field_var(field)) ?? "",
                type: string(axc_registration_field_type(field)) ?? "text-single",
                label: string(axc_registration_field_label(field)),
                description: string(axc_registration_field_description(field)),
                required: axc_registration_field_required(field),
                hidden: axc_registration_field_hidden(field),
                fixed: axc_registration_field_fixed(field),
                values: values,
                media: mediaItems
            ))
        }

        return RegistrationChallenge(
            kind: kind,
            title: string(axc_registration_challenge_title(challenge)),
            instructions: string(axc_registration_challenge_instructions(challenge)),
            outOfBandURL: string(axc_registration_challenge_oob_url(challenge)).flatMap(URL.init(string:)),
            outOfBandDescription: string(axc_registration_challenge_oob_description(challenge)),
            fields: fields
        )
    }
    // swiftlint:disable:next file_length
}
