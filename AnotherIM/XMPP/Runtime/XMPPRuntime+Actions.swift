import AnotherXMPPC
import Foundation

extension XMPPRuntime {
    @discardableResult
    func refreshBlocking(account: BareJID) throws -> XMPPOperationID {
        try perform(try requiredClientID(for: account), operation: axc_client_blocking_refresh)
    }

    @discardableResult
    func unblock(_ jids: [String], account: BareJID) throws -> XMPPOperationID {
        guard !jids.isEmpty else {
            throw XMPPError.from(code: AXC_STATUS_INVALID_ARGUMENT)
        }
        let values = try jids.map(TemporaryCString.init)
        let pointers: [UnsafePointer<CChar>?] = values.map(\.constPointer)
        return try perform(try requiredClientID(for: account)) { client, operationID in
            pointers.withUnsafeBufferPointer { buffer in
                axc_client_unblock(client, operationID, buffer.baseAddress, buffer.count)
            }
        }
    }

    @discardableResult
    func unblockAll(account: BareJID) throws -> XMPPOperationID {
        try perform(try requiredClientID(for: account), operation: axc_client_unblock_all)
    }

    @discardableResult
    func changePassword(_ password: String, account: BareJID) throws -> XMPPOperationID {
        let password = try TemporaryCString(password)
        return try perform(try requiredClientID(for: account)) { client, operationID in
            axc_client_registration_change_password(client, operationID, password.constPointer)
        }
    }

    @discardableResult
    func unregister(account: BareJID) throws -> XMPPOperationID {
        try perform(try requiredClientID(for: account), operation: axc_client_registration_unregister)
    }

    @discardableResult
    func cancelRegistration(for clientID: XMPPClientID) throws -> XMPPOperationID {
        try perform(clientID, operation: axc_client_registration_cancel)
    }

    @discardableResult
    func clearMessageHistory(account: BareJID) throws -> XMPPOperationID {
        try perform(try requiredClientID(for: account), operation: axc_client_message_clear_history)
    }

    @discardableResult
    func networkChanged() throws -> [XMPPOperationID] {
        try accountClients.values.map { clientID in
            try perform(clientID, operation: axc_client_network_changed)
        }
    }

    @discardableResult
    func fetchRoster(for account: BareJID) throws -> XMPPOperationID {
        try perform(try requiredClientID(for: account), operation: axc_client_roster_refresh)
    }

    @discardableResult
    func setRosterItem(
        _ jid: BareJID,
        name: String?,
        groups: [String],
        account: BareJID
    ) throws -> XMPPOperationID {
        let clientID = try requiredClientID(for: account)
        let jidCString = try TemporaryCString(jid.rawValue)
        let nameCString = try name.map(TemporaryCString.init)
        let groupStrings = try groups.map(TemporaryCString.init)
        let groupPointers: [UnsafePointer<CChar>?] = groupStrings.map(\.constPointer)
        var update = axc_roster_update_t()
        update.jid = jidCString.constPointer
        update.name = nameCString?.constPointer
        return try perform(clientID) { client, operationID in
            groupPointers.withUnsafeBufferPointer { buffer in
                update.groups = buffer.baseAddress
                update.group_count = buffer.count
                return axc_client_roster_set(client, operationID, &update)
            }
        }
    }

    @discardableResult
    func removeRosterItem(_ jid: BareJID, account: BareJID) throws -> XMPPOperationID {
        let jidCString = try TemporaryCString(jid.rawValue)
        return try perform(try requiredClientID(for: account)) { client, operationID in
            axc_client_roster_remove(client, operationID, jidCString.constPointer)
        }
    }

    @discardableResult
    func setPresenceAvailable(
        show: PresenceShow = .available,
        status: String? = nil,
        priority: Int = 0,
        account: BareJID
    ) throws -> XMPPOperationID {
        let statusCString = try status.map(TemporaryCString.init)
        var update = axc_presence_update_t()
        update.show = show.cValue
        update.status = statusCString?.constPointer
        update.priority = Int32(priority)
        return try perform(try requiredClientID(for: account)) { client, operationID in
            axc_client_presence_available(client, operationID, &update)
        }
    }

    @discardableResult
    func setPresenceUnavailable(status: String? = nil, account: BareJID) throws -> XMPPOperationID {
        let statusCString = try status.map(TemporaryCString.init)
        return try perform(try requiredClientID(for: account)) { client, operationID in
            axc_client_presence_unavailable(client, operationID, statusCString?.constPointer)
        }
    }

    @discardableResult
    func subscribe(to jid: BareJID, account: BareJID) throws -> XMPPOperationID {
        try presenceAction(axc_client_presence_subscribe, jid: jid, account: account)
    }

    @discardableResult
    func approveSubscription(from jid: BareJID, account: BareJID) throws -> XMPPOperationID {
        try presenceAction(axc_client_presence_approve, jid: jid, account: account)
    }

    @discardableResult
    func unsubscribe(from jid: BareJID, account: BareJID) throws -> XMPPOperationID {
        try presenceAction(axc_client_presence_unsubscribe, jid: jid, account: account)
    }

    @discardableResult
    func rejectSubscription(from jid: BareJID, account: BareJID) throws -> XMPPOperationID {
        try presenceAction(axc_client_presence_deny, jid: jid, account: account)
    }

    @discardableResult
    func fetchNick(_ jid: BareJID, account: BareJID) throws -> XMPPOperationID {
        let jidCString = try TemporaryCString(jid.rawValue)
        return try perform(try requiredClientID(for: account)) { client, operationID in
            axc_client_nick_get(client, operationID, jidCString.constPointer)
        }
    }

    @discardableResult
    func setNick(_ nick: String?, account: BareJID) throws -> XMPPOperationID {
        let nickCString = try TemporaryCString(nick ?? "")
        return try perform(try requiredClientID(for: account)) { client, operationID in
            axc_client_nick_set(client, operationID, nickCString.constPointer)
        }
    }

    @discardableResult
    func setAvatar(_ avatar: AvatarPublish, account: BareJID) throws -> XMPPOperationID {
        guard avatar.mimeType.lowercased() == "image/png" else {
            throw XMPPError.from(code: AXC_STATUS_UNSUPPORTED)
        }
        guard avatar.width <= UInt32(UInt16.max), avatar.height <= UInt32(UInt16.max) else {
            throw XMPPError.from(code: AXC_STATUS_OVERFLOW)
        }
        let clientID = try requiredClientID(for: account)
        return try avatar.data.withUnsafeBytes { bytes in
            try perform(clientID) { client, operationID in
                axc_client_avatar_publish(
                    client,
                    operationID,
                    bytes.baseAddress?.assumingMemoryBound(to: UInt8.self),
                    bytes.count,
                    UInt16(avatar.width),
                    UInt16(avatar.height)
                )
            }
        }
    }

    @discardableResult
    func clearAvatar(account: BareJID) throws -> XMPPOperationID {
        try perform(try requiredClientID(for: account), operation: axc_client_avatar_clear)
    }

    @discardableResult
    func refreshAvatar(_ jid: BareJID, account: BareJID) throws -> XMPPOperationID {
        let jidCString = try TemporaryCString(jid.rawValue)
        return try perform(try requiredClientID(for: account)) { client, operationID in
            axc_client_avatar_refresh(client, operationID, jidCString.constPointer)
        }
    }

    @discardableResult
    func completeAvatarHTTP(
        requestID: UInt64,
        status: axc_status_t,
        data: Data?,
        clientID: XMPPClientID
    ) throws -> XMPPOperationID {
        if status != AXC_STATUS_OK {
            return try perform(clientID) { client, operationID in
                axc_client_avatar_http_complete(
                    client,
                    operationID,
                    requestID,
                    status,
                    nil,
                    0
                )
            }
        }

        guard let data, !data.isEmpty else {
            throw XMPPError.from(code: AXC_STATUS_INVALID_ARGUMENT)
        }
        return try data.withUnsafeBytes { bytes in
            try perform(clientID) { client, operationID in
                axc_client_avatar_http_complete(
                    client,
                    operationID,
                    requestID,
                    status,
                    bytes.baseAddress?.assumingMemoryBound(to: UInt8.self),
                    bytes.count
                )
            }
        }
    }

    @discardableResult
    func fetchVCard(_ jid: BareJID, account: BareJID) throws -> XMPPOperationID {
        let jidCString = try TemporaryCString(jid.rawValue)
        return try perform(try requiredClientID(for: account)) { client, operationID in
            axc_client_vcard_get(client, operationID, jidCString.constPointer)
        }
    }

    @discardableResult
    func setVCard(_ update: VCardUpdate, account: BareJID) throws -> XMPPOperationID {
        let fullName = try update.fullName.map(TemporaryCString.init)
        let nickname = try update.nickname.map(TemporaryCString.init)
        return try perform(try requiredClientID(for: account)) { client, operationID in
            axc_client_vcard_set(
                client,
                operationID,
                fullName?.constPointer,
                nickname?.constPointer
            )
        }
    }

    @discardableResult
    func fetchBookmarks(for account: BareJID) throws -> XMPPOperationID {
        try perform(try requiredClientID(for: account), operation: axc_client_bookmarks_refresh)
    }

    @discardableResult
    func setBookmark(_ update: BookmarkUpdate, account: BareJID) throws -> XMPPOperationID {
        let room = try TemporaryCString(update.roomJID.rawValue)
        let name = try update.name.map(TemporaryCString.init)
        let nick = try update.nick.map(TemporaryCString.init)
        let password = try update.password.map(TemporaryCString.init)
        let extensions = try update.extensionsXML.map(TemporaryCString.init)
        var value = axc_bookmark_update_t()
        value.room_jid = room.constPointer
        value.name = name?.constPointer
        value.autojoin = update.autojoin
        value.nick = nick?.constPointer
        value.password = password?.constPointer
        value.extensions_xml = extensions?.constPointer
        return try perform(try requiredClientID(for: account)) { client, operationID in
            axc_client_bookmark_set(client, operationID, &value)
        }
    }

    @discardableResult
    func removeBookmark(_ roomJID: BareJID, account: BareJID) throws -> XMPPOperationID {
        let room = try TemporaryCString(roomJID.rawValue)
        return try perform(try requiredClientID(for: account)) { client, operationID in
            axc_client_bookmark_remove(client, operationID, room.constPointer)
        }
    }

    @discardableResult
    func setCarbonsEnabled(_: Bool, account: BareJID) throws -> XMPPOperationID {
        try completeLocalOperation(try requiredClientID(for: account))
    }

    @discardableResult
    func setOMEMOEnabled(_ enabled: Bool, account: BareJID) throws -> XMPPOperationID {
        guard enabled else {
            throw XMPPError.from(code: AXC_STATUS_UNSUPPORTED)
        }
        return try completeLocalOperation(try requiredClientID(for: account))
    }

    @discardableResult
    func confirmOMEMOPlaintext(for jid: BareJID, account: BareJID) throws -> XMPPOperationID {
        let jidCString = try TemporaryCString(jid.rawValue)
        return try perform(try requiredClientID(for: account)) { client, operationID in
            axc_client_omemo_confirm_plaintext(client, operationID, jidCString.constPointer)
        }
    }

    @discardableResult
    func resumeOMEMOEncrypted(for jid: BareJID, account: BareJID) throws -> XMPPOperationID {
        let jidCString = try TemporaryCString(jid.rawValue)
        return try perform(try requiredClientID(for: account)) { client, operationID in
            axc_client_omemo_resume_encrypted(client, operationID, jidCString.constPointer)
        }
    }

    @discardableResult
    func syncOMEMO(for jid: BareJID, account: BareJID) throws -> XMPPOperationID {
        let clientID = try requiredOnlineAccountClientID(account)
        let jidCString = try TemporaryCString(jid.rawValue)
        let operationID = try perform(clientID) { client, operationID in
            axc_client_omemo_sync_peer(client, operationID, jidCString.constPointer)
        }
        publishLocal(
            clientID: clientID,
            kind: .omemoSyncStarted(OMEMOSync(
                operationID: operationID,
                jid: jid,
                status: .discoveringDevices,
                revision: 0
            ))
        )
        return operationID
    }

    @discardableResult
    func resetOMEMOSessions(for jid: BareJID, account: BareJID) throws -> XMPPOperationID {
        let jidCString = try TemporaryCString(jid.rawValue)
        return try perform(try requiredClientID(for: account)) { client, operationID in
            axc_client_omemo_reset_peer(client, operationID, jidCString.constPointer)
        }
    }

    @discardableResult
    func setOMEMOTrust(
        _ trust: OMEMOTrust,
        identity: OMEMOIdentitySnapshot,
        account: BareJID
    ) throws -> XMPPOperationID {
        guard trust.isUserSettable else {
            throw XMPPError.from(code: AXC_STATUS_INVALID_ARGUMENT)
        }
        let jidCString = try TemporaryCString(identity.jid.rawValue)
        return try perform(try requiredClientID(for: account)) { client, operationID in
            axc_client_omemo_set_trust(
                client,
                operationID,
                identity.protocol.cValue,
                jidCString.constPointer,
                identity.deviceID,
                trust.cValue
            )
        }
    }

    @discardableResult
    func fallbackOMEMOMessageToPlaintext(
        _ localID: String,
        account: BareJID
    ) throws -> XMPPOperationID {
        let localCString = try TemporaryCString(localID)
        return try perform(try requiredOnlineAccountClientID(account)) { client, operationID in
            axc_client_message_fallback_to_plaintext(client, operationID, localCString.constPointer)
        }
    }

    func sendText(
        _ body: String,
        to dialogJID: BareJID,
        account: BareJID
    ) async throws -> MessageSendHandle {
        let clientID = try requiredOnlineAccountClientID(account)
        let dialog = try TemporaryCString(dialogJID.rawValue)
        let bodyCString = try TemporaryCString(body)
        let operationID = try perform(clientID) { client, operationID in
            axc_client_message_send(
                client,
                operationID,
                dialog.constPointer,
                bodyCString.constPointer,
                nil,
                0,
                false
            )
        }
        let result = try await waitForCompletion(operationID, clientID: clientID)
        guard let localID = result.messageIdentifier, !localID.isEmpty else {
            throw XMPPError.from(code: AXC_STATUS_INTERNAL)
        }
        return MessageSendHandle(localID: localID)
    }

    func sendDraft(
        _ body: String?,
        attachments: [MessageAttachmentDraft],
        localID: String,
        to dialogJID: BareJID,
        account: BareJID
    ) async throws -> MessageSendHandle {
        guard !attachments.isEmpty, attachments.count <= Int(AXC_ATTACHMENT_PUBLIC_MAX) else {
            throw XMPPError.from(code: AXC_STATUS_INVALID_ARGUMENT)
        }
        let clientID = try requiredOnlineAccountClientID(account)
        let dialog = try TemporaryCString(dialogJID.rawValue)
        let local = try TemporaryCString(localID)
        let bodyCString = try body.map(TemporaryCString.init)
        let drafts = try attachments.map(MessageAttachmentDraftCValue.init)
        let values = drafts.map(\.value)
        let operationID = try perform(clientID) { client, operationID in
            values.withUnsafeBufferPointer { buffer in
                axc_client_message_send_with_identifier(
                    client,
                    operationID,
                    local.constPointer,
                    dialog.constPointer,
                    bodyCString?.constPointer,
                    buffer.baseAddress,
                    buffer.count,
                    false
                )
            }
        }
        withExtendedLifetime(drafts) {}
        let result = try await waitForCompletion(operationID, clientID: clientID)
        guard result.messageIdentifier == localID else {
            throw XMPPError.from(code: AXC_STATUS_INTERNAL)
        }
        return MessageSendHandle(localID: localID)
    }

    func messageExists(_ localID: String, account: BareJID) async throws -> Bool {
        let client = try requiredClientPointer(for: try requiredClientID(for: account))
        let local = try TemporaryCString(localID)
        var pointer: OpaquePointer?
        let result = axc_client_message_detail(client, local.constPointer, &pointer)
        if result == AXC_STATUS_NOT_FOUND {
            return false
        }
        try checkXMPP(result)
        if let detail = pointer {
            var pointer: OpaquePointer? = detail
            axc_message_detail_free(&pointer)
        }
        return true
    }

    func messagePageSnapshot(
        for dialogJID: BareJID,
        before cursor: MessageCursor? = nil,
        limit: Int = 50,
        account: BareJID
    ) throws -> MessagePage {
        guard limit > 0 else {
            throw XMPPError.from(code: AXC_STATUS_INVALID_ARGUMENT)
        }
        let clientID = try requiredClientID(for: account)
        return try messagePageSnapshot(
            for: dialogJID,
            before: cursor,
            limit: limit,
            clientID: clientID
        )
    }

    @discardableResult
    func loadMessagePage(
        for dialogJID: BareJID,
        before cursor: MessageCursor? = nil,
        limit: Int = 50,
        account: BareJID
    ) throws -> XMPPOperationID {
        guard limit > 0 else {
            throw XMPPError.from(code: AXC_STATUS_INVALID_ARGUMENT)
        }
        let clientID = try requiredClientID(for: account)
        let page = try messagePageSnapshot(
            for: dialogJID,
            before: cursor,
            limit: limit,
            clientID: clientID
        )
        publishLocal(
            clientID: clientID,
            kind: .messagePageLoaded(page)
        )
        return page.operationID
    }

    @discardableResult
    func fetchOlderMessages(
        for dialogJID: BareJID,
        limit: UInt32 = 50,
        account: BareJID
    ) async throws -> XMPPOperationID {
        let clientID = try requiredOnlineAccountClientID(account)
        let dialog = try TemporaryCString(dialogJID.rawValue)
        let operationID = try perform(clientID) { client, operationID in
            axc_client_message_archive_fetch_older(
                client,
                operationID,
                dialog.constPointer,
                limit
            )
        }
        _ = try await waitForCompletion(operationID, clientID: clientID)
        return operationID
    }

    @discardableResult
    func loadMessageDetail(_ localID: String, account: BareJID) throws -> XMPPOperationID {
        let clientID = try requiredClientID(for: account)
        let client = try requiredClientPointer(for: clientID)
        let local = try TemporaryCString(localID)
        var pointer: OpaquePointer?
        try checkXMPP(axc_client_message_detail(client, local.constPointer, &pointer))
        guard let detail = pointer else {
            throw XMPPError.from(code: AXC_STATUS_INTERNAL)
        }
        defer {
            var pointer: OpaquePointer? = detail
            axc_message_detail_free(&pointer)
        }
        guard let item = axc_message_detail_item(detail), let message = messageSnapshot(item.pointee) else {
            throw XMPPError.from(code: AXC_STATUS_CORRUPT)
        }
        let operationID = allocateOperationID()
        publishLocal(
            clientID: clientID,
            kind: .messageDetailLoaded(MessageDetail(operationID: operationID, message: message))
        )
        return operationID
    }

    @discardableResult
    func markReadThrough(_ localID: String, account: BareJID) throws -> XMPPOperationID {
        let clientID = try requiredClientID(for: account)
        let client = try requiredClientPointer(for: clientID)
        let local = try TemporaryCString(localID)
        var pointer: OpaquePointer?
        try checkXMPP(axc_client_message_detail(client, local.constPointer, &pointer))
        guard let detail = pointer else {
            throw XMPPError.from(code: AXC_STATUS_INTERNAL)
        }
        defer {
            var pointer: OpaquePointer? = detail
            axc_message_detail_free(&pointer)
        }
        guard let item = axc_message_detail_item(detail), let dialog = string(item.pointee.dialog_jid) else {
            throw XMPPError.from(code: AXC_STATUS_CORRUPT)
        }
        let dialogCString = try TemporaryCString(dialog)
        return try perform(clientID) { client, operationID in
            axc_client_message_mark_read(
                client,
                operationID,
                dialogCString.constPointer,
                local.constPointer
            )
        }
    }

    @discardableResult
    func retryMessage(_ localID: String, account: BareJID) throws -> XMPPOperationID {
        let local = try TemporaryCString(localID)
        return try perform(try requiredOnlineAccountClientID(account)) { client, operationID in
            axc_client_message_retry_message(client, operationID, local.constPointer)
        }
    }

    @discardableResult
    func sendReceipt(for semantic: MessageSemantic, account: BareJID) throws -> XMPPOperationID {
        guard let targetID = semantic.targetID ?? semantic.stanzaID else {
            throw XMPPError.from(code: AXC_STATUS_INVALID_ARGUMENT)
        }
        let recipientCString = try TemporaryCString(semantic.fromJID)
        let target = try TemporaryCString(targetID)
        return try perform(try requiredOnlineAccountClientID(account)) { client, operationID in
            axc_client_message_send_receipt(
                client,
                operationID,
                recipientCString.constPointer,
                target.constPointer,
                AXC_MESSAGE_KIND_CHAT
            )
        }
    }

    @discardableResult
    func sendDisplayed(for semantic: MessageSemantic, account: BareJID) throws -> XMPPOperationID {
        guard let targetID = semantic.targetID ?? semantic.stanzaID else {
            throw XMPPError.from(code: AXC_STATUS_INVALID_ARGUMENT)
        }
        let dialog = try TemporaryCString(semantic.dialogJID.rawValue)
        let target = try TemporaryCString(targetID)
        return try perform(try requiredOnlineAccountClientID(account)) { client, operationID in
            axc_client_message_send_displayed(
                client,
                operationID,
                dialog.constPointer,
                target.constPointer
            )
        }
    }

    @discardableResult
    func sendChatState(
        _ state: MessageChatState,
        to dialogJID: BareJID,
        account: BareJID
    ) throws -> XMPPOperationID {
        let dialog = try TemporaryCString(dialogJID.rawValue)
        return try perform(try requiredOnlineAccountClientID(account)) { client, operationID in
            axc_client_message_send_chat_state(
                client,
                operationID,
                dialog.constPointer,
                state.cValue
            )
        }
    }

    func requiredOnlineAccountClientID(_ account: BareJID) throws -> XMPPClientID {
        let clientID = try requiredClientID(for: account)
        guard clients[clientID]?.state.permitsOnlineActions == true else {
            throw XMPPError.from(code: AXC_STATUS_BUSY)
        }
        return clientID
    }
}

private extension XMPPRuntime {
    func messagePageSnapshot(
        for dialogJID: BareJID,
        before cursor: MessageCursor?,
        limit: Int,
        clientID: XMPPClientID
    ) throws -> MessagePage {
        let client = try requiredClientPointer(for: clientID)
        let dialog = try TemporaryCString(dialogJID.rawValue)
        let localID = try cursor.map { try TemporaryCString($0.localID) }
        var cCursor = axc_message_cursor_t()
        if let cursor {
            cCursor.timestamp = cursor.timestamp
            cCursor.archive_sequence = cursor.archiveSequence
            cCursor.local_id = localID?.constPointer
        }
        var pointer: OpaquePointer?
        let result: axc_status_t
        if cursor == nil {
            result = axc_client_message_page(
                client,
                dialog.constPointer,
                limit,
                nil,
                &pointer
            )
        } else {
            result = withUnsafePointer(to: &cCursor) { cursorPointer in
                axc_client_message_page(
                    client,
                    dialog.constPointer,
                    limit,
                    cursorPointer,
                    &pointer
                )
            }
        }
        try checkXMPP(result)
        guard let page = pointer else {
            throw XMPPError.from(code: AXC_STATUS_INTERNAL)
        }
        defer {
            var pointer: OpaquePointer? = page
            axc_message_page_free(&pointer)
        }
        return try copyMessagePage(page, operationID: allocateOperationID())
    }

    func presenceAction(
        _ function: (OpaquePointer?, UInt64, UnsafePointer<CChar>?) -> axc_status_t,
        jid: BareJID,
        account: BareJID
    ) throws -> XMPPOperationID {
        let jidCString = try TemporaryCString(jid.rawValue)
        return try perform(try requiredClientID(for: account)) { client, operationID in
            function(client, operationID, jidCString.constPointer)
        }
    }

    func copyMessagePage(_ page: OpaquePointer, operationID: XMPPOperationID) throws -> MessagePage {
        guard
            let dialogValue = string(axc_message_page_dialog_jid(page)),
            let dialogJID = try? BareJID(dialogValue)
        else {
            throw XMPPError.from(code: AXC_STATUS_CORRUPT)
        }
        var messages: [MessageSnapshot] = []
        for index in 0 ..< axc_message_page_count(page) {
            if let item = axc_message_page_item_at(page, index), let message = messageSnapshot(item.pointee) {
                messages.append(message)
            }
        }
        let beforeLocalID = string(axc_message_page_before_local_id(page))
        let before = beforeLocalID.map {
            MessageCursor(
                timestamp: axc_message_page_before_timestamp(page),
                archiveSequence: axc_message_page_before_archive_sequence(page),
                localID: $0
            )
        }
        return MessagePage(
            operationID: operationID,
            dialogJID: dialogJID,
            items: messages,
            hasMore: axc_message_page_has_more(page),
            before: before
        )
    }
}

extension PresenceShow {
    var cValue: axc_presence_snapshot_show_t {
        switch self {
        case .available: AXC_PRESENCE_SNAPSHOT_AVAILABLE
        case .chat: AXC_PRESENCE_SNAPSHOT_CHAT
        case .away: AXC_PRESENCE_SNAPSHOT_AWAY
        case .extendedAway: AXC_PRESENCE_SNAPSHOT_XA
        case .doNotDisturb: AXC_PRESENCE_SNAPSHOT_DND
        }
    }
}

private final class MessageAttachmentDraftCValue {
    let sharingID: TemporaryCString
    let remoteURI: TemporaryCString
    let name: TemporaryCString
    let mediaType: TemporaryCString
    let thumbnailDataURI: TemporaryCString?
    var value: axc_attachment_draft_t

    init(_ draft: MessageAttachmentDraft) throws {
        sharingID = try TemporaryCString(draft.id.uuidString.lowercased())
        guard let remoteValue = draft.remoteURI else {
            throw XMPPError.from(code: AXC_STATUS_INVALID_ARGUMENT)
        }
        remoteURI = try TemporaryCString(remoteValue)
        name = try TemporaryCString(draft.name)
        mediaType = try TemporaryCString(draft.mediaType)
        thumbnailDataURI = try draft.thumbnailDataURI.map(TemporaryCString.init)
        value = axc_attachment_draft_t()
        value.sharing_id = sharingID.constPointer
        value.remote_uri = remoteURI.constPointer
        value.name = name.constPointer
        value.media_type = mediaType.constPointer
        value.thumbnail_data_uri = thumbnailDataURI?.constPointer
        value.cipher = AXC_ATTACHMENT_PUBLIC_CIPHER_AES_256_GCM
        value.disposition = AXC_ATTACHMENT_PUBLIC_DISPOSITION_ATTACHMENT
        value.plain_size = draft.plainByteCount
        value.cipher_size = draft.cipherByteCount
        value.duration_ms = draft.durationMilliseconds
        value.width = draft.width
        value.height = draft.height
        value.has_duration = draft.durationMilliseconds > 0
        value.has_width = draft.width > 0
        value.has_height = draft.height > 0
        copy(draft.key, into: &value.key)
        copy(draft.iv, into: &value.iv)
        copy(draft.plainSHA256, into: &value.plain_sha256)
        copy(draft.cipherSHA256, into: &value.cipher_sha256)
        value.has_key = draft.key.count == Int(AXC_ATTACHMENT_PUBLIC_KEY_SIZE)
        value.has_iv = draft.iv.count == Int(AXC_ATTACHMENT_PUBLIC_IV_SIZE)
        value.has_plain_sha256 = draft.plainSHA256.count == Int(AXC_ATTACHMENT_PUBLIC_HASH_SIZE)
        value.has_cipher_sha256 = draft.cipherSHA256.count == Int(AXC_ATTACHMENT_PUBLIC_HASH_SIZE)
    }

    private func copy<T>(_ data: Data, into value: inout T) {
        _ = withUnsafeMutableBytes(of: &value) { destination in
            data.prefix(destination.count).copyBytes(to: destination)
        }
    }
}
