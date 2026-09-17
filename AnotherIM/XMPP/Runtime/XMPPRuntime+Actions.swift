import AnotherXMPPC
import Foundation

extension XMPPRuntime {
    @discardableResult
    func refreshBlocking(account: BareJID) throws -> XMPPOperationID {
        try perform(try requiredClientID(for: account), operation: axc_client_blocking_refresh)
    }

    @discardableResult
    func block(_ jids: [String], account: BareJID) throws -> XMPPOperationID {
        guard !jids.isEmpty else {
            throw XMPPError.from(code: AXC_STATUS_INVALID_ARGUMENT)
        }
        let values = try jids.map(TemporaryCString.init)
        let pointers: [UnsafePointer<CChar>?] = values.map(\.constPointer)
        return try perform(try requiredClientID(for: account)) { client, operationID in
            pointers.withUnsafeBufferPointer { buffer in
                axc_client_block(client, operationID, buffer.baseAddress, buffer.count)
            }
        }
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
    func requestSoftwareVersion(jid: String, account: BareJID) throws -> XMPPOperationID {
        let jidCString = try TemporaryCString(jid)
        let clientID = try requiredClientID(for: account)
        let client = try requiredClientPointer(for: clientID)
        let operationID = allocateOperationID()
        let result = axc_client_software_version_request(
            client,
            operationID.rawValue,
            jidCString.constPointer
        )
        guard result == AXC_STATUS_OK else {
            throw XMPPError.from(code: result, operationID: operationID.rawValue)
        }
        return operationID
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

    func enablePush(
        serviceJID: String,
        node: String,
        options: [String: String],
        account: BareJID
    ) async throws {
        let clientID = try requiredOnlineAccountClientID(account)
        let serviceJIDCString = try TemporaryCString(serviceJID)
        let nodeCString = try TemporaryCString(node)
        let optionStrings = try options.sorted { $0.key < $1.key }.map {
            (try TemporaryCString($0.key), try TemporaryCString($0.value))
        }
        let optionValues = optionStrings.map { pair in
            var option = axc_push_option_t()
            option.variable = pair.0.constPointer
            option.value = pair.1.constPointer
            return option
        }
        let operationID = try perform(clientID) { client, operationID in
            optionValues.withUnsafeBufferPointer { buffer in
                var registration = axc_push_registration_t()
                registration.service_jid = serviceJIDCString.constPointer
                registration.node = nodeCString.constPointer
                registration.options = buffer.baseAddress
                registration.option_count = buffer.count
                return axc_client_push_enable(client, operationID, &registration)
            }
        }
        _ = try await waitForCompletion(operationID, clientID: clientID)
    }

    func disablePush(serviceJID: String, node: String? = nil, account: BareJID) async throws {
        let clientID = try requiredOnlineAccountClientID(account)
        let serviceJIDCString = try TemporaryCString(serviceJID)
        let nodeCString = try node.map(TemporaryCString.init)
        let operationID = try perform(clientID) { client, operationID in
            axc_client_push_disable(
                client,
                operationID,
                serviceJIDCString.constPointer,
                nodeCString?.constPointer
            )
        }
        _ = try await waitForCompletion(operationID, clientID: clientID)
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
    func setInitialPresence(
        show: PresenceShow = .available,
        status: String? = nil,
        priority: Int = 0,
        account: BareJID
    ) throws -> XMPPOperationID {
        var update = axc_presence_update_t()
        update.show = show.cValue
        update.priority = Int32(priority)
        return try perform(try requiredClientID(for: account)) { client, operationID in
            guard let status else {
                return axc_client_presence_set_initial(client, operationID, &update)
            }
            return status.withCString { statusPointer in
                update.status = statusPointer
                return axc_client_presence_set_initial(client, operationID, &update)
            }
        }
    }

    @discardableResult
    func setPresenceAvailable(
        show: PresenceShow = .available,
        status: String? = nil,
        priority: Int = 0,
        account: BareJID
    ) throws -> XMPPOperationID {
        var update = axc_presence_update_t()
        update.show = show.cValue
        update.priority = Int32(priority)
        return try perform(try requiredClientID(for: account)) { client, operationID in
            guard let status else {
                return axc_client_presence_available(client, operationID, &update)
            }
            return status.withCString { statusPointer in
                update.status = statusPointer
                return axc_client_presence_available(client, operationID, &update)
            }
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
        return try perform(
            try requiredClientID(for: account),
            completionHint: .vCard(jid)
        ) { client, operationID in
            axc_client_vcard_get(client, operationID, jidCString.constPointer)
        }
    }

    @discardableResult
    func setVCard(_ update: VCardUpdate, account: BareJID) throws -> XMPPOperationID {
        let fullName = try update.fullName.map(TemporaryCString.init)
        let nickname = try update.nickname.map(TemporaryCString.init)
        return try perform(
            try requiredClientID(for: account),
            completionHint: .vCard(account)
        ) { client, operationID in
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
                status: .discoveringDevices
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
        let attachmentIDs = try attachments.map { try TemporaryCString($0.attachmentID) }
        let pointers: [UnsafePointer<CChar>?] = attachmentIDs.map(\.constPointer)
        let operationID = try perform(clientID) { client, operationID in
            pointers.withUnsafeBufferPointer { buffer in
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
        withExtendedLifetime(attachmentIDs) {}
        let result = try await waitForCompletion(operationID, clientID: clientID)
        guard result.messageIdentifier == localID else {
            throw XMPPError.from(code: AXC_STATUS_INTERNAL)
        }
        return MessageSendHandle(localID: localID)
    }

    func messageExists(_ localID: String, account: BareJID) async throws -> Bool {
        let client = try requiredClientPointer(for: try requiredClientID(for: account))
        let local = try TemporaryCString(localID)
        var pointer: UnsafeMutablePointer<axc_message_detail_t>?
        let result = axc_client_message_detail(client, local.constPointer, &pointer)
        if result == AXC_STATUS_NOT_FOUND {
            return false
        }
        try checkXMPP(result)
        if let detail = pointer {
            var pointer: UnsafeMutablePointer<axc_message_detail_t>? = detail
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

    func messageDetailSnapshot(_ localID: String, account: BareJID) throws -> MessageSnapshot {
        let clientID = try requiredClientID(for: account)
        let client = try requiredClientPointer(for: clientID)
        let local = try TemporaryCString(localID)
        var pointer: UnsafeMutablePointer<axc_message_detail_t>?
        try checkXMPP(axc_client_message_detail(client, local.constPointer, &pointer))
        guard let detail = pointer else {
            throw XMPPError.from(code: AXC_STATUS_INTERNAL)
        }
        defer {
            var pointer: UnsafeMutablePointer<axc_message_detail_t>? = detail
            axc_message_detail_free(&pointer)
        }
        guard let item = detail.pointee.item, let message = messageSnapshot(item.pointee) else {
            throw XMPPError.from(code: AXC_STATUS_CORRUPT)
        }
        return message
    }

    @discardableResult
    func loadMessageDetail(_ localID: String, account: BareJID) throws -> XMPPOperationID {
        let clientID = try requiredClientID(for: account)
        let client = try requiredClientPointer(for: clientID)
        let local = try TemporaryCString(localID)
        var pointer: UnsafeMutablePointer<axc_message_detail_t>?
        try checkXMPP(axc_client_message_detail(client, local.constPointer, &pointer))
        guard let detail = pointer else {
            throw XMPPError.from(code: AXC_STATUS_INTERNAL)
        }
        defer {
            var pointer: UnsafeMutablePointer<axc_message_detail_t>? = detail
            axc_message_detail_free(&pointer)
        }
        guard let item = detail.pointee.item, let message = messageSnapshot(item.pointee) else {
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
        let local = try TemporaryCString(localID)
        return try perform(try requiredClientID(for: account)) { client, operationID in
            axc_client_message_mark_read(client, operationID, local.constPointer)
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

    @discardableResult
    func editMessage(_ localID: String, body: String, account: BareJID) async throws -> XMPPOperationID {
        let clientID = try requiredOnlineAccountClientID(account)
        let local = try TemporaryCString(localID)
        let bodyCString = try TemporaryCString(body)
        let operationID = try perform(clientID) { client, operationID in
            axc_client_message_edit(client, operationID, local.constPointer, bodyCString.constPointer)
        }
        _ = try await waitForCompletion(operationID, clientID: clientID)
        return operationID
    }

    @discardableResult
    func replyMessage(to localID: String, body: String, account: BareJID) async throws -> XMPPOperationID {
        let clientID = try requiredOnlineAccountClientID(account)
        let local = try TemporaryCString(localID)
        let bodyCString = try TemporaryCString(body)
        let operationID = try perform(clientID) { client, operationID in
            axc_client_message_reply(
                client,
                operationID,
                local.constPointer,
                bodyCString.constPointer,
                false
            )
        }
        _ = try await waitForCompletion(operationID, clientID: clientID)
        return operationID
    }

    @discardableResult
    func setReactions(
        _ reactions: [String],
        for localID: String,
        account: BareJID
    ) async throws -> XMPPOperationID {
        let clientID = try requiredOnlineAccountClientID(account)
        let local = try TemporaryCString(localID)
        let reactionValues = try reactions.map(TemporaryCString.init)
        let pointers: [UnsafePointer<CChar>?] = reactionValues.map(\.constPointer)
        let operationID = try perform(clientID) { client, operationID in
            pointers.withUnsafeBufferPointer { buffer in
                axc_client_message_set_reactions(
                    client,
                    operationID,
                    local.constPointer,
                    buffer.baseAddress,
                    buffer.count
                )
            }
        }
        withExtendedLifetime(reactionValues) {}
        _ = try await waitForCompletion(operationID, clientID: clientID)
        return operationID
    }

    @discardableResult
    func retractMessage(_ localID: String, account: BareJID) async throws -> XMPPOperationID {
        let clientID = try requiredOnlineAccountClientID(account)
        let local = try TemporaryCString(localID)
        let operationID = try perform(clientID) { client, operationID in
            axc_client_message_retract(client, operationID, local.constPointer)
        }
        _ = try await waitForCompletion(operationID, clientID: clientID)
        return operationID
    }

    func requiredOnlineAccountClientID(_ account: BareJID) throws -> XMPPClientID {
        let clientID = try requiredClientID(for: account)
        guard try clientState(clientID).permitsOnlineActions else {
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
        var pointer: UnsafeMutablePointer<axc_message_page_t>?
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
            var pointer: UnsafeMutablePointer<axc_message_page_t>? = page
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

    func copyMessagePage(
        _ page: UnsafeMutablePointer<axc_message_page_t>,
        operationID: XMPPOperationID
    ) throws -> MessagePage {
        let value = page.pointee
        guard
            let dialogValue = string(value.dialog_jid),
            let dialogJID = try? BareJID(dialogValue)
        else {
            throw XMPPError.from(code: AXC_STATUS_CORRUPT)
        }
        var messages: [MessageSnapshot] = []
        if let items = value.items {
            messages.reserveCapacity(value.count)
            for index in 0 ..< value.count {
                if let message = messageSnapshot(items[index]) {
                    messages.append(message)
                }
            }
        }
        let beforeLocalID = string(value.before.local_id)
        let before = beforeLocalID.map {
            MessageCursor(
                timestamp: value.before.timestamp,
                archiveSequence: value.before.archive_sequence,
                localID: $0
            )
        }
        return MessagePage(
            operationID: operationID,
            dialogJID: dialogJID,
            items: messages,
            hasMore: value.has_more,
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
