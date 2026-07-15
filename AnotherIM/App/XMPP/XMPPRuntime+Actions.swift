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
    func setRosterItem(
        _ jid: BareJID,
        name: String?,
        groups: [String],
        account: BareJID
    ) throws -> XMPPOperationID {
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
    func setPresenceAvailable(
        show: PresenceShow = .available,
        status: String? = nil,
        priority: Int = 0,
        account: BareJID
    ) throws -> XMPPOperationID {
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
}

private extension XMPPRuntime {
    func requiredAccountClientID(_ account: BareJID) throws -> XMPPClientID {
        guard let clientID = accountClients[account] else {
            throw XMPPError.from(code: AXC_ERROR_NOT_FOUND)
        }
        return clientID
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
