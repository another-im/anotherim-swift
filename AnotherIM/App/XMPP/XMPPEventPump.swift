import AnotherXMPPC
import Foundation
#if canImport(os)
    import os
#endif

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
    // swiftlint:disable:next function_body_length
    static func copy(event: OpaquePointer) -> CopiedXMPPEvent {
        let type = axc_event_type(event)
        let clientID = XMPPClientID(rawValue: axc_event_client_id(event))
        let sequence = axc_event_sequence(event)
        let error = eventError(event)
        var submission: OwnedRegistrationSubmission?
        var snapshotHint: XMPPSnapshotHint?
        let kind: XMPPEventKind

        if type == AXC_EVENT_STARTED {
            kind = .started
        } else if type == AXC_EVENT_STOPPED {
            kind = .stopped
        } else if type == AXC_EVENT_ERROR {
            kind = .error(error)
        } else if type == AXC_EVENT_DISCONNECTED {
            kind = .disconnected(error.code == 0 ? nil : error)
        } else if type == AXC_EVENT_CERTIFICATE_CHALLENGE, let challenge = axc_event_certificate_challenge(event) {
            kind = .certificateChallenge(copyCertificate(challenge))
        } else if type == AXC_EVENT_TLS_CONNECTED {
            kind = .tlsConnected
        } else if type == AXC_EVENT_SASL_SUCCESS {
            kind = .saslSucceeded
        } else if type == AXC_EVENT_SASL_FAILED {
            kind = .saslFailed(error)
        } else if type == AXC_EVENT_BOUND {
            kind = .bound
        } else if type == AXC_EVENT_SM_ENABLED {
            kind = .streamManagementEnabled
        } else if type == AXC_EVENT_SM_FAILED {
            kind = .streamManagementFailed(error)
        } else if type == AXC_EVENT_SM_RESUMED {
            kind = .streamManagementResumed
        } else if type == AXC_EVENT_SM_RESUME_FAILED {
            kind = .streamManagementResumeFailed(error)
        } else if type == AXC_EVENT_SESSION_READY {
            kind = .sessionReady
        } else if type == AXC_EVENT_MAM_INITIAL_READY {
            kind = .mamInitialReady
        } else if type == AXC_EVENT_INITIAL_SYNC_COMPLETE {
            kind = .initialSyncComplete
        } else if type == AXC_EVENT_ROSTER_READY || type == AXC_EVENT_ROSTER_CHANGED {
            snapshotHint = .roster
            kind = .ignored(type: type.rawValue)
        } else if type == AXC_EVENT_PRESENCE_CHANGED {
            snapshotHint = .presence
            kind = .ignored(type: type.rawValue)
        } else if
            type == AXC_EVENT_SUBSCRIPTION_REQUEST,
            let presence = axc_event_presence(event),
            let jid = copyBareJID(presence.pointee.jid)
        {
            snapshotHint = .presence
            kind = .subscriptionRequest(jid)
        } else if
            type == AXC_EVENT_SUBSCRIPTION_APPROVED,
            let presence = axc_event_presence(event),
            let jid = copyBareJID(presence.pointee.jid)
        {
            snapshotHint = .presence
            kind = .subscriptionApproved(jid)
        } else if
            type == AXC_EVENT_SUBSCRIPTION_REMOVED,
            let presence = axc_event_presence(event),
            let jid = copyBareJID(presence.pointee.jid)
        {
            snapshotHint = .presence
            kind = .subscriptionRemoved(jid)
        } else if
            type == AXC_EVENT_NICK_CHANGED,
            let nick = axc_event_nick(event),
            let copiedNick = copyNick(nick.pointee)
        {
            kind = .nickChanged(copiedNick)
        } else if
            type == AXC_EVENT_AVATAR_CHANGED,
            let avatar = axc_event_avatar(event),
            let jid = copyBareJID(avatar.pointee.jid)
        {
            snapshotHint = .avatar(jid)
            kind = .ignored(type: type.rawValue)
        } else if
            type == AXC_EVENT_VCARD_CHANGED,
            let vCard = axc_event_vcard(event),
            let jid = copyBareJID(vCard.pointee.jid)
        {
            snapshotHint = .vCard(jid)
            kind = .ignored(type: type.rawValue)
        } else if type == AXC_EVENT_BOOKMARK_CHANGED {
            snapshotHint = .bookmarks
            kind = .ignored(type: type.rawValue)
        } else if
            type == AXC_EVENT_MESSAGE_RECEIVED || type == AXC_EVENT_MESSAGE_UPDATED || type == AXC_EVENT_MESSAGE_INSERTED,
            let message = axc_event_message(event),
            let copiedMessage = copyMessageChange(message.pointee)
        {
            snapshotHint = .chats
            kind = .messageChanged(copiedMessage)
        } else if
            type == AXC_EVENT_MESSAGE_PAGE_LOADED,
            let page = axc_event_message_page(event),
            let copiedPage = copyMessagePage(page)
        {
            kind = .messagePageLoaded(copiedPage)
        } else if
            type == AXC_EVENT_MESSAGE_DETAIL_LOADED,
            let detail = axc_event_message_detail(event),
            let copiedDetail = copyMessageDetail(detail)
        {
            kind = .messageDetailLoaded(copiedDetail)
        } else if
            type == AXC_EVENT_MESSAGE_SEMANTIC,
            let semantic = axc_event_message_semantic(event),
            let copiedSemantic = copyMessageSemantic(semantic.pointee)
        {
            kind = .messageSemantic(copiedSemantic)
        } else if
            type == AXC_EVENT_MESSAGE_SYNC_STARTED,
            let sync = axc_event_message_sync(event)
        {
            kind = .messageSyncStarted(copyMessageSync(sync.pointee))
        } else if
            type == AXC_EVENT_MESSAGE_SYNC_FINISHED,
            let sync = axc_event_message_sync(event)
        {
            snapshotHint = .chats
            kind = .messageSyncFinished(copyMessageSync(sync.pointee))
        } else if type == AXC_EVENT_MESSAGE_SYNC_FAILED {
            let sync = axc_event_message_sync(event).map { copyMessageSync($0.pointee) }
            kind = .messageSyncFailed(sync: sync, error: error)
        } else if type == AXC_EVENT_OMEMO_SELF_READY {
            kind = .omemoSelfReady
        } else if
            type == AXC_EVENT_OMEMO_IDENTITY_CHANGED,
            let identity = axc_event_omemo_identity(event),
            let copiedIdentity = copyOMEMOIdentityChange(identity.pointee)
        {
            snapshotHint = .omemoIdentities(copiedIdentity.identity.jid)
            kind = .omemoIdentityChanged(copiedIdentity)
        } else if
            type == AXC_EVENT_OMEMO_DIALOG_CHANGED,
            let dialog = axc_event_omemo_dialog(event)
        {
            if let jid = copyBareJID(dialog.pointee.jid) {
                snapshotHint = .omemoDialog(jid)
                kind = .ignored(type: type.rawValue)
            } else {
                kind = .omemoDialogsInvalidated
            }
        } else if
            type == AXC_EVENT_OMEMO_SYNC_STARTED,
            let sync = axc_event_omemo_sync(event),
            let copiedSync = copyOMEMOSync(sync.pointee)
        {
            kind = .omemoSyncStarted(copiedSync)
        } else if
            type == AXC_EVENT_OMEMO_SYNC_FINISHED,
            let sync = axc_event_omemo_sync(event),
            let copiedSync = copyOMEMOSync(sync.pointee)
        {
            snapshotHint = .omemoDialog(copiedSync.jid)
            kind = .omemoSyncFinished(copiedSync)
        } else if type == AXC_EVENT_OMEMO_SYNC_FAILED {
            let sync = axc_event_omemo_sync(event).flatMap { copyOMEMOSync($0.pointee) }
            let syncError = error.code == AXC_OK.rawValue
                ? XMPPError.from(code: AXC_ERROR_INTERNAL)
                : error
            kind = .omemoSyncFailed(sync: sync, error: syncError)
        } else if
            type == AXC_EVENT_REGISTRATION_CHALLENGE,
            let registration = axc_event_registration(event),
            let challenge = registration.pointee.challenge
        {
            if let pointer = axc_registration_submission_new(challenge) {
                submission = OwnedRegistrationSubmission(pointer: pointer)
            }
            kind = .registrationChallenge(copyRegistration(challenge))
        } else if
            type == AXC_EVENT_REGISTRATION_SUCCEEDED,
            let registration = axc_event_registration(event)
        {
            kind = .registrationSucceeded(copyRegistrationSuccess(registration.pointee.success))
        } else if type == AXC_EVENT_REGISTRATION_FAILED {
            kind = .registrationFailed(error)
        } else if type == AXC_EVENT_ACTION_RESULT, let result = axc_event_action_result(event) {
            kind = .actionResult(copyActionResult(result.pointee, eventError: error))
        } else if type == AXC_EVENT_LIFECYCLE_CHANGED, let lifecycle = axc_event_lifecycle(event) {
            kind = .lifecycleChanged(copyLifecycle(lifecycle.pointee, error: error))
        } else {
            kind = .ignored(type: type.rawValue)
        }

        return CopiedXMPPEvent(
            event: XMPPEvent(clientID: clientID, sequence: sequence, kind: kind),
            registrationSubmission: submission,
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

    static func copyMessageDetail(_ detail: OpaquePointer) -> MessageSnapshot? {
        guard let item = axc_message_detail_item(detail) else { return nil }
        return messageSnapshot(item.pointee)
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
        var value = source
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

    static func appendProblem(
        _ mask: UInt32,
        _ problem: axc_certificate_problem_t,
        _ label: String,
        to problems: inout [String]
    ) {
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
}

#if DEBUG && canImport(os)
    private let xmppLog = Logger(subsystem: "im.narayana.anotherim", category: "XMPP")

    func anotherIMXMPPLogCallback(
        _ record: UnsafePointer<axc_log_record_t>?,
        _: UnsafeMutableRawPointer?
    ) {
        guard let record else { return }
        let value = record.pointee
        let level = axc_log_level_name(value.level).map(String.init(cString:)) ?? "UNKNOWN"
        let subsystem = string(value.subsystem) ?? "axc"
        let message = string(value.message) ?? ""
        xmppLog.debug(
            "[\(level, privacy: .public)] [\(subsystem, privacy: .public)] client=\(value.client_id) generation=\(value.connection_generation) sequence=\(value.sequence) \(message, privacy: .public)"
        )
    }
#endif
