import AnotherXMPPC
import Foundation

extension XMPPRuntime {
    @discardableResult
    func networkChanged() throws -> [XMPPOperationID] {
        try accountClients.values.map { clientID in
            try send(clientID, factory: axc_action_make_network_changed)
        }
    }

    @discardableResult
    func fetchRoster(for account: BareJID) throws -> XMPPOperationID {
        try send(requiredAccountClientID(account), factory: axc_action_make_roster_fetch)
    }

    @discardableResult
    func setRosterItem(_ jid: BareJID, name: String?, groups: [String], account: BareJID) throws -> XMPPOperationID {
        let clientID = try requiredAccountClientID(account)
        let jidCString = try TemporaryCString(jid.rawValue)
        let nameCString = try name.map(TemporaryCString.init)
        let groupStrings = try groups.map(TemporaryCString.init)
        let groupPointers = groupStrings.map { Optional($0.constPointer) }

        return try send(clientID) { action, operationID in
            groupPointers.withUnsafeBufferPointer { buffer in
                axc_action_make_roster_set_item(
                    action,
                    operationID,
                    jidCString.constPointer,
                    nameCString?.constPointer,
                    buffer.baseAddress,
                    buffer.count
                )
            }
        }
    }

    @discardableResult
    func removeRosterItem(_ jid: BareJID, account: BareJID) throws -> XMPPOperationID {
        let jidCString = try TemporaryCString(jid.rawValue)
        return try send(requiredAccountClientID(account)) { action, operationID in
            axc_action_make_roster_remove_item(action, operationID, jidCString.constPointer)
        }
    }

    @discardableResult
    func setPresenceAvailable(show: PresenceShow = .available, status: String? = nil, priority: Int = 0, account: BareJID) throws -> XMPPOperationID {
        let statusCString = try status.map(TemporaryCString.init)
        return try send(requiredAccountClientID(account)) { action, operationID in
            axc_action_make_presence_available(
                action,
                operationID,
                show.cValue,
                statusCString?.constPointer,
                Int32(priority)
            )
        }
    }

    @discardableResult
    func setPresenceUnavailable(status: String? = nil, account: BareJID) throws -> XMPPOperationID {
        let statusCString = try status.map(TemporaryCString.init)
        return try send(requiredAccountClientID(account)) { action, operationID in
            axc_action_make_presence_unavailable(
                action,
                operationID,
                statusCString?.constPointer
            )
        }
    }

    @discardableResult
    func subscribe(to jid: BareJID, account: BareJID) throws -> XMPPOperationID {
        try presenceAction(axc_action_make_presence_subscribe, jid: jid, account: account)
    }

    @discardableResult
    func approveSubscription(from jid: BareJID, account: BareJID) throws -> XMPPOperationID {
        try presenceAction(axc_action_make_presence_subscribed, jid: jid, account: account)
    }

    @discardableResult
    func unsubscribe(from jid: BareJID, account: BareJID) throws -> XMPPOperationID {
        try presenceAction(axc_action_make_presence_unsubscribe, jid: jid, account: account)
    }

    @discardableResult
    func rejectSubscription(from jid: BareJID, account: BareJID) throws -> XMPPOperationID {
        try presenceAction(axc_action_make_presence_unsubscribed, jid: jid, account: account)
    }

    @discardableResult
    func setNick(_ nick: String?, account: BareJID) throws -> XMPPOperationID {
        let nickCString = try nick.map(TemporaryCString.init)
        return try send(requiredAccountClientID(account)) { action, operationID in
            axc_action_make_nick_set(action, operationID, nickCString?.constPointer)
        }
    }

    @discardableResult
    func setAvatar(_ avatar: AvatarPublish, account: BareJID) throws -> XMPPOperationID {
        let mimeCString = try TemporaryCString(avatar.mimeType)
        return try avatar.data.withUnsafeBytes { buffer in
            var publish = axc_avatar_publish_t(
                data: buffer.baseAddress?.assumingMemoryBound(to: UInt8.self),
                data_length: buffer.count,
                mime: mimeCString.constPointer,
                width: avatar.width,
                height: avatar.height
            )
            return try send(requiredAccountClientID(account)) { action, operationID in
                axc_action_make_avatar_set(action, operationID, &publish)
            }
        }
    }

    @discardableResult
    func clearAvatar(account: BareJID) throws -> XMPPOperationID {
        try send(requiredAccountClientID(account), factory: axc_action_make_avatar_clear)
    }

    @discardableResult
    func fetchVCard(_ jid: BareJID, account: BareJID) throws -> XMPPOperationID {
        let jidCString = try TemporaryCString(jid.rawValue)
        return try send(requiredAccountClientID(account)) { action, operationID in
            axc_action_make_vcard_get(action, operationID, jidCString.constPointer)
        }
    }

    @discardableResult
    func setVCard(_ update: VCardUpdate, account: BareJID) throws -> XMPPOperationID {
        let fullNameCString = try update.fullName.map(TemporaryCString.init)
        let nicknameCString = try update.nickname.map(TemporaryCString.init)
        var value = axc_vcard_update_t(
            full_name: fullNameCString?.constPointer,
            nickname: nicknameCString?.constPointer
        )
        return try send(requiredAccountClientID(account)) { action, operationID in
            axc_action_make_vcard_set(action, operationID, &value)
        }
    }

    @discardableResult
    func fetchBookmarks(for account: BareJID) throws -> XMPPOperationID {
        try send(requiredAccountClientID(account), factory: axc_action_make_bookmarks_fetch)
    }

    @discardableResult
    func setBookmark(_ update: BookmarkUpdate, account: BareJID) throws -> XMPPOperationID {
        let roomCString = try TemporaryCString(update.roomJID.rawValue)
        let nameCString = try update.name.map(TemporaryCString.init)
        let nickCString = try update.nick.map(TemporaryCString.init)
        let passwordCString = try update.password.map(TemporaryCString.init)
        let extensionsCString = try update.extensionsXML.map(TemporaryCString.init)
        var value = axc_bookmark_update_t(
            room_jid: roomCString.constPointer,
            name: nameCString?.constPointer,
            autojoin: update.autojoin,
            nick: nickCString?.constPointer,
            password: passwordCString?.constPointer,
            extensions_xml: extensionsCString?.constPointer
        )
        return try send(requiredAccountClientID(account)) { action, operationID in
            axc_action_make_bookmark_set(action, operationID, &value)
        }
    }

    @discardableResult
    func removeBookmark(_ roomJID: BareJID, account: BareJID) throws -> XMPPOperationID {
        let roomCString = try TemporaryCString(roomJID.rawValue)
        return try send(requiredAccountClientID(account)) { action, operationID in
            axc_action_make_bookmark_remove(action, operationID, roomCString.constPointer)
        }
    }

    @discardableResult
    func setCarbonsEnabled(_ enabled: Bool, account: BareJID) throws -> XMPPOperationID {
        try send(requiredAccountClientID(account)) { action, operationID in
            axc_action_make_carbons_set_enabled(action, operationID, enabled)
        }
    }

    @discardableResult
    func setOMEMOEnabled(_ enabled: Bool, account: BareJID) throws -> XMPPOperationID {
        try send(requiredAccountClientID(account)) { action, operationID in
            axc_action_make_omemo_set_enabled(action, operationID, enabled)
        }
    }

    @discardableResult
    func setOMEMOGlobalPolicy(_ policy: OMEMOPolicy, account: BareJID) throws -> XMPPOperationID {
        try send(requiredAccountClientID(account)) { action, operationID in
            axc_action_make_omemo_set_global_policy(action, operationID, policy.cValue)
        }
    }

    @discardableResult
    func setOMEMODialogPolicy(_ policy: OMEMOPolicy, for jid: BareJID, account: BareJID) throws -> XMPPOperationID {
        let jidCString = try TemporaryCString(jid.rawValue)
        return try send(requiredAccountClientID(account)) { action, operationID in
            axc_action_make_omemo_set_dialog_policy(
                action,
                operationID,
                jidCString.constPointer,
                policy.cValue
            )
        }
    }

    @discardableResult
    func clearOMEMODialogPolicy(for jid: BareJID, account: BareJID) throws -> XMPPOperationID {
        let jidCString = try TemporaryCString(jid.rawValue)
        return try send(requiredAccountClientID(account)) { action, operationID in
            axc_action_make_omemo_clear_dialog_policy(
                action,
                operationID,
                jidCString.constPointer
            )
        }
    }

    @discardableResult
    func syncOMEMO(for jid: BareJID, account: BareJID) throws -> XMPPOperationID {
        let jidCString = try TemporaryCString(jid.rawValue)
        return try send(requiredOnlineAccountClientID(account)) { action, operationID in
            axc_action_make_omemo_sync_peer(action, operationID, jidCString.constPointer)
        }
    }

    @discardableResult
    func resetOMEMOSessions(for jid: BareJID, account: BareJID) throws -> XMPPOperationID {
        let jidCString = try TemporaryCString(jid.rawValue)
        return try send(requiredAccountClientID(account)) { action, operationID in
            axc_action_make_omemo_reset_sessions(action, operationID, jidCString.constPointer)
        }
    }

    @discardableResult
    func setOMEMOTrust(_ trust: OMEMOTrust, identity: OMEMOIdentitySnapshot, account: BareJID) throws -> XMPPOperationID {
        guard trust != .unknown else {
            throw XMPPError.from(code: AXC_ERROR_INVALID_ARGUMENT)
        }
        let jidCString = try TemporaryCString(identity.jid.rawValue)
        return try send(requiredAccountClientID(account)) { action, operationID in
            axc_action_make_omemo_set_trust(
                action,
                operationID,
                jidCString.constPointer,
                identity.protocol.cValue,
                identity.deviceID,
                trust.cValue
            )
        }
    }

    @discardableResult
    func fallbackOMEMOMessageToPlaintext(_ localID: String, account: BareJID) throws -> XMPPOperationID {
        let localCString = try TemporaryCString(localID)
        return try send(requiredOnlineAccountClientID(account)) { action, operationID in
            axc_action_make_omemo_fallback_to_plaintext(
                action,
                operationID,
                localCString.constPointer
            )
        }
    }

    func sendText(
        _ body: String,
        to dialogJID: BareJID,
        account: BareJID
    ) async throws -> MessageSendHandle {
        let clientID = try requiredOnlineAccountClientID(account)
        let dialogCString = try TemporaryCString(dialogJID.rawValue)
        let bodyCString = try TemporaryCString(body)
        let localID = UUID().uuidString.lowercased()
        let localCString = try TemporaryCString(localID)
        let operationID = try send(clientID, expectsActionResult: false) { action, operationID in
            axc_action_make_message_send_text(
                action,
                operationID,
                dialogCString.constPointer,
                bodyCString.constPointer,
                localCString.constPointer
            )
        }
        return try await waitForMessageSubmission(
            operationID: operationID,
            clientID: clientID,
            localID: localID
        )
    }

    func sendDraft(
        _ body: String?,
        attachments: [MessageAttachmentDraft],
        localID: String,
        to dialogJID: BareJID,
        account: BareJID
    ) async throws -> MessageSendHandle {
        guard !attachments.isEmpty, attachments.count <= Int(AXC_MESSAGE_ATTACHMENT_MAX) else {
            throw XMPPError.from(code: AXC_ERROR_INVALID_ARGUMENT)
        }
        let clientID = try requiredOnlineAccountClientID(account)
        let dialogCString = try TemporaryCString(dialogJID.rawValue)
        let bodyCString = try body.map(TemporaryCString.init)
        let localCString = try TemporaryCString(localID)
        let draftValues = try attachments.map(MessageAttachmentDraftCValue.init)
        let attachmentValues = draftValues.map(\.value)

        let operationID = try send(clientID, expectsActionResult: false) { action, operationID in
            attachmentValues.withUnsafeBufferPointer { buffer in
                axc_action_make_message_send_draft(
                    action,
                    operationID,
                    dialogCString.constPointer,
                    bodyCString?.constPointer,
                    buffer.baseAddress,
                    buffer.count,
                    localCString.constPointer
                )
            }
        }
        withExtendedLifetime(draftValues) {}
        return try await waitForMessageSubmission(
            operationID: operationID,
            clientID: clientID,
            localID: localID
        )
    }

    func messageExists(_ localID: String, account: BareJID) async throws -> Bool {
        let clientID = try requiredAccountClientID(account)
        let localCString = try TemporaryCString(localID)
        let operationID = try send(clientID, expectsActionResult: false) { action, operationID in
            axc_action_make_message_load_detail(action, operationID, localCString.constPointer)
        }
        do {
            _ = try await waitForMessageDetail(operationID: operationID, clientID: clientID)
            return true
        } catch let error as XMPPError where error.code == Int32(AXC_ERROR_INTERNAL.rawValue) {
            return false
        }
    }

    @discardableResult
    func loadMessagePage(for dialogJID: BareJID, before cursor: MessageCursor? = nil, limit: Int = 50, account: BareJID) throws -> XMPPOperationID {
        guard limit > 0, limit <= Int(AXC_MESSAGE_PAGE_LIMIT_MAX) else {
            throw XMPPError.from(code: AXC_ERROR_INVALID_ARGUMENT)
        }
        let clientID = try requiredAccountClientID(account)
        let dialogCString = try TemporaryCString(dialogJID.rawValue)

        if let cursor {
            let localCString = try TemporaryCString(cursor.localID)
            return try send(clientID, expectsActionResult: false) { action, operationID in
                axc_action_make_message_load_page_before(
                    action,
                    operationID,
                    dialogCString.constPointer,
                    cursor.timestamp,
                    cursor.archiveSequence,
                    localCString.constPointer,
                    limit
                )
            }
        }

        return try send(clientID, expectsActionResult: false) { action, operationID in
            axc_action_make_message_load_page(
                action,
                operationID,
                dialogCString.constPointer,
                0,
                limit
            )
        }
    }

    @discardableResult
    func loadMessageDetail(_ localID: String, account: BareJID) throws -> XMPPOperationID {
        let localCString = try TemporaryCString(localID)
        return try send(requiredAccountClientID(account), expectsActionResult: false) { action, operationID in
            axc_action_make_message_load_detail(action, operationID, localCString.constPointer)
        }
    }

    @discardableResult
    func markReadThrough(_ localID: String, account: BareJID) throws -> XMPPOperationID {
        let localCString = try TemporaryCString(localID)
        return try send(requiredAccountClientID(account)) { action, operationID in
            axc_action_make_message_mark_read_through(action, operationID, localCString.constPointer)
        }
    }

    @discardableResult
    func retryMessage(_ localID: String, account: BareJID) throws -> XMPPOperationID {
        let localCString = try TemporaryCString(localID)
        return try send(requiredOnlineAccountClientID(account)) { action, operationID in
            axc_action_make_message_retry(action, operationID, localCString.constPointer)
        }
    }

    @discardableResult
    func sendReceipt(for semantic: MessageSemantic, account: BareJID) throws -> XMPPOperationID {
        try sendSemantic(semantic, account: account, factory: axc_action_make_message_send_receipt)
    }

    @discardableResult
    func sendDisplayed(for semantic: MessageSemantic, account: BareJID) throws -> XMPPOperationID {
        try sendSemantic(semantic, account: account, factory: axc_action_make_message_send_displayed)
    }

    @discardableResult
    func sendChatState(_ state: MessageChatState, to dialogJID: BareJID, account: BareJID) throws -> XMPPOperationID {
        let dialogCString = try TemporaryCString(dialogJID.rawValue)
        return try send(requiredOnlineAccountClientID(account)) { action, operationID in
            axc_action_make_message_send_chat_state(
                action,
                operationID,
                dialogCString.constPointer,
                state.cValue
            )
        }
    }
}

extension XMPPRuntime {
    func requiredOnlineAccountClientID(_ account: BareJID) throws -> XMPPClientID {
        let clientID = try requiredAccountClientID(account)
        guard clients[clientID]?.state.permitsOnlineActions == true else {
            throw XMPPError.from(code: AXC_ERROR_WOULD_BLOCK)
        }
        return clientID
    }
}

private extension XMPPRuntime {
    func requiredAccountClientID(_ account: BareJID) throws -> XMPPClientID {
        guard let clientID = accountClients[account] else {
            throw XMPPError.from(code: AXC_ERROR_NOT_FOUND)
        }
        return clientID
    }

    func sendSemantic(
        _ semantic: MessageSemantic,
        account: BareJID,
        factory: (UnsafeMutablePointer<OpaquePointer?>, UInt64, UnsafePointer<axc_message_semantic_event_t>?) -> axc_error_t
    ) throws -> XMPPOperationID {
        let dialogCString = try TemporaryCString(semantic.dialogJID.rawValue)
        let fromCString = try TemporaryCString(semantic.fromJID)
        let toCString = try TemporaryCString(semantic.toJID)
        let stanzaCString = try semantic.stanzaID.map(TemporaryCString.init)
        let targetCString = try semantic.targetID.map(TemporaryCString.init)
        var value = axc_message_semantic_event_t(
            kind: semantic.kind.cValue,
            source: semantic.source.cValue,
            direction: semantic.direction.cValue,
            dialog_jid: dialogCString.constPointer,
            from_jid: fromCString.constPointer,
            to_jid: toCString.constPointer,
            stanza_id: stanzaCString?.constPointer,
            target_id: targetCString?.constPointer,
            server_timestamp: semantic.serverTimestamp
        )
        return try send(requiredOnlineAccountClientID(account)) { action, operationID in
            factory(action, operationID, &value)
        }
    }

    func presenceAction(
        _ factory: (UnsafeMutablePointer<OpaquePointer?>, UInt64, UnsafePointer<CChar>?) -> axc_error_t,
        jid: BareJID,
        account: BareJID
    ) throws -> XMPPOperationID {
        let jidCString = try TemporaryCString(jid.rawValue)
        return try send(requiredAccountClientID(account)) { action, operationID in
            factory(action, operationID, jidCString.constPointer)
        }
    }
}

private extension PresenceShow {
    var cValue: axc_presence_show_t {
        switch self {
        case .available:
            return AXC_PRESENCE_SHOW_NONE

        case .chat:
            return AXC_PRESENCE_SHOW_CHAT

        case .away:
            return AXC_PRESENCE_SHOW_AWAY

        case .extendedAway:
            return AXC_PRESENCE_SHOW_XA

        case .doNotDisturb:
            return AXC_PRESENCE_SHOW_DND
        }
    }
}

private final class MessageAttachmentDraftCValue {
    let value: axc_message_attachment_draft_t

    private let remoteURI: TemporaryCString
    private let name: TemporaryCString
    private let mediaType: TemporaryCString
    private let thumbnailDataURI: TemporaryCString?
    private let key: OwnedAttachmentBytes
    private let iv: OwnedAttachmentBytes
    private let plainSHA256: OwnedAttachmentBytes
    private let cipherSHA256: OwnedAttachmentBytes

    init(_ draft: MessageAttachmentDraft) throws {
        let tagSize = Int64(AXC_ATTACHMENT_TAG_SIZE)
        guard
            let remoteValue = draft.remoteURI,
            draft.plainByteCount >= 0,
            draft.plainByteCount <= Int64.max - tagSize,
            draft.cipherByteCount == draft.plainByteCount + tagSize,
            attachmentSecureHTTPURL(remoteValue) != nil,
            remoteValue.utf8.count <= Int(AXC_MESSAGE_ATTACHMENT_URI_MAX),
            draft.name.utf8.count <= Int(AXC_MESSAGE_ATTACHMENT_NAME_MAX),
            draft.mediaType.utf8.count <= Int(AXC_MESSAGE_ATTACHMENT_MEDIA_TYPE_MAX),
            (draft.thumbnailDataURI?.utf8.count ?? 0)
                <= Int(AXC_MESSAGE_ATTACHMENT_THUMBNAIL_URI_MAX),
            draft.key.count == Int(AXC_ATTACHMENT_KEY_SIZE),
            draft.iv.count == Int(AXC_ATTACHMENT_IV_SIZE),
            draft.plainSHA256.count == Int(AXC_ATTACHMENT_HASH_SIZE),
            draft.cipherSHA256.count == Int(AXC_ATTACHMENT_HASH_SIZE)
        else {
            throw XMPPError.from(code: AXC_ERROR_INVALID_ARGUMENT)
        }
        remoteURI = try TemporaryCString(remoteValue)
        name = try TemporaryCString(draft.name)
        mediaType = try TemporaryCString(draft.mediaType)
        thumbnailDataURI = try draft.thumbnailDataURI.map(TemporaryCString.init)
        key = try OwnedAttachmentBytes(draft.key)
        iv = try OwnedAttachmentBytes(draft.iv)
        plainSHA256 = try OwnedAttachmentBytes(draft.plainSHA256)
        cipherSHA256 = try OwnedAttachmentBytes(draft.cipherSHA256)
        value = axc_message_attachment_draft_t(
            remote_uri: remoteURI.constPointer,
            name: name.constPointer,
            media_type: mediaType.constPointer,
            thumbnail_data_uri: thumbnailDataURI?.constPointer,
            plain_size: draft.plainByteCount,
            cipher_size: draft.cipherByteCount,
            duration_ms: draft.durationMilliseconds,
            width: draft.width,
            height: draft.height,
            disposition: draft.mediaType.hasPrefix("image/")
                || draft.mediaType.hasPrefix("video/")
                || draft.mediaType.hasPrefix("audio/")
                ? AXC_ATTACHMENT_DISPOSITION_INLINE
                : AXC_ATTACHMENT_DISPOSITION_ATTACHMENT,
            key: UnsafePointer(key.pointer),
            iv: UnsafePointer(iv.pointer),
            plain_sha256: UnsafePointer(plainSHA256.pointer),
            cipher_sha256: UnsafePointer(cipherSHA256.pointer)
        )
    }
}

private final class OwnedAttachmentBytes {
    let pointer: UnsafeMutablePointer<UInt8>
    private let count: Int

    init(_ data: Data) throws {
        guard !data.isEmpty else {
            throw XMPPError.from(code: AXC_ERROR_INVALID_ARGUMENT)
        }
        count = data.count
        guard let pointer = malloc(count)?.assumingMemoryBound(to: UInt8.self) else {
            throw XMPPError.from(code: AXC_ERROR_OUT_OF_MEMORY)
        }
        self.pointer = pointer
        data.copyBytes(to: pointer, count: count)
    }

    deinit {
        memset(pointer, 0, count)
        free(pointer)
    }
}

private extension XMPPRuntime {
    func cancelMessageSubmission(_ operationID: XMPPOperationID) {
        guard let pending = pendingMessageSubmissions.removeValue(forKey: operationID) else { return }
        pending.continuation.resume(throwing: CancellationError())
    }

    func cancelMessageDetail(_ operationID: XMPPOperationID) {
        guard let pending = pendingMessageDetails.removeValue(forKey: operationID) else { return }
        pending.continuation.resume(throwing: CancellationError())
    }

    func waitForMessageSubmission(
        operationID: XMPPOperationID,
        clientID: XMPPClientID,
        localID: String
    ) async throws -> MessageSendHandle {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                pendingMessageSubmissions[operationID] = PendingMessageSubmission(
                    clientID: clientID,
                    localID: localID,
                    continuation: continuation
                )
            }
        } onCancel: {
            Task {
                await self.cancelMessageSubmission(operationID)
            }
        }
    }

    func waitForMessageDetail(
        operationID: XMPPOperationID,
        clientID: XMPPClientID
    ) async throws -> MessageSnapshot {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                pendingMessageDetails[operationID] = PendingMessageDetail(
                    clientID: clientID,
                    continuation: continuation
                )
            }
        } onCancel: {
            Task {
                await self.cancelMessageDetail(operationID)
            }
        }
    }
}
