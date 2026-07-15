import AnotherXMPPC
import Foundation

extension XMPPRuntime {
    func chatSnapshot(for account: BareJID) throws -> ChatSnapshot {
        try chatSnapshot(clientID: requiredClientID(for: account))
    }

    func rosterSnapshot(for account: BareJID) throws -> RosterSnapshot {
        try rosterSnapshot(clientID: requiredClientID(for: account))
    }

    func presenceSnapshot(for account: BareJID) throws -> PresenceRosterSnapshot {
        try presenceSnapshot(clientID: requiredClientID(for: account))
    }

    func avatarSnapshot(for jid: BareJID, account: BareJID) throws -> AvatarSnapshot? {
        try avatarSnapshot(jid: jid, clientID: requiredClientID(for: account))
    }

    func vCardSnapshot(for jid: BareJID, account: BareJID) throws -> VCardSnapshot? {
        try vCardSnapshot(jid: jid, clientID: requiredClientID(for: account))
    }

    func bookmarkSnapshots(for account: BareJID) throws -> [BookmarkSnapshot] {
        try bookmarkSnapshots(clientID: requiredClientID(for: account))
    }

    func omemoDialogSnapshot(for jid: BareJID, account: BareJID) throws -> OMEMODialogSnapshot {
        try omemoDialogSnapshot(jid: jid, clientID: requiredClientID(for: account))
    }

    func omemoIdentitySnapshots(for jid: BareJID, account: BareJID) throws -> [OMEMOIdentitySnapshot] {
        try omemoIdentitySnapshots(jid: jid, clientID: requiredClientID(for: account))
    }

    func omemoGlobalPolicy(for account: BareJID) throws -> OMEMOPolicy {
        let client = try requiredClientPointer(for: requiredClientID(for: account))
        var value = AXC_OMEMO_POLICY_PREFER_ENCRYPTED
        try checkXMPP(axc_client_omemo_global_policy(client, &value))
        return OMEMOPolicy(value)
    }

    func omemoDialogPolicyOverride(
        for jid: BareJID,
        account: BareJID
    ) throws -> OMEMODialogPolicyOverride {
        let client = try requiredClientPointer(for: requiredClientID(for: account))
        let jidCString = try TemporaryCString(jid.rawValue)
        var hasOverride = false
        var value = AXC_OMEMO_POLICY_PREFER_ENCRYPTED
        try checkXMPP(axc_client_omemo_dialog_policy_override(
            client,
            jidCString.constPointer,
            &hasOverride,
            &value
        ))
        return OMEMODialogPolicyOverride(
            hasOverride: hasOverride,
            policy: OMEMOPolicy(value)
        )
    }

    func clientID(for account: BareJID) -> XMPPClientID? {
        accountClients[account]
    }

    func account(for clientID: XMPPClientID) -> BareJID? {
        clients[clientID]?.purpose.account
    }

    func activeAccounts() -> [BareJID] {
        accountClients.keys.sorted()
    }
}

extension XMPPRuntime {
    func snapshotEvent(
        for hint: XMPPSnapshotHint,
        clientID: XMPPClientID,
        account: BareJID?,
        sequence: UInt64
    ) throws -> XMPPEvent? {
        switch hint {
        case .chats:
            return XMPPEvent(
                clientID: clientID,
                account: account,
                sequence: sequence,
                kind: .chatsChanged(try chatSnapshot(clientID: clientID))
            )
        case .roster:
            return XMPPEvent(
                clientID: clientID,
                account: account,
                sequence: sequence,
                kind: .rosterChanged(try rosterSnapshot(clientID: clientID))
            )
        case .presence:
            return XMPPEvent(
                clientID: clientID,
                account: account,
                sequence: sequence,
                kind: .presenceChanged(try presenceSnapshot(clientID: clientID))
            )
        case .avatar(let jid):
            return XMPPEvent(
                clientID: clientID,
                account: account,
                sequence: sequence,
                kind: .avatarChanged(
                    jid: jid,
                    avatar: try avatarSnapshot(jid: jid, clientID: clientID)
                )
            )
        case .vCard(let jid):
            return XMPPEvent(
                clientID: clientID,
                account: account,
                sequence: sequence,
                kind: .vCardChanged(
                    jid: jid,
                    vCard: try vCardSnapshot(jid: jid, clientID: clientID)
                )
            )
        case .bookmarks:
            return XMPPEvent(
                clientID: clientID,
                account: account,
                sequence: sequence,
                kind: .bookmarksChanged(try bookmarkSnapshots(clientID: clientID))
            )
        case .omemoDialog(let jid):
            return XMPPEvent(
                clientID: clientID,
                account: account,
                sequence: sequence,
                kind: .omemoDialogChanged(try omemoDialogSnapshot(jid: jid, clientID: clientID))
            )
        case .omemoIdentities(let jid):
            return XMPPEvent(
                clientID: clientID,
                account: account,
                sequence: sequence,
                kind: .omemoIdentitiesChanged(
                    jid: jid,
                    identities: try omemoIdentitySnapshots(jid: jid, clientID: clientID)
                )
            )
        }
    }
}

private extension XMPPRuntime {
    func requiredClientID(for account: BareJID) throws -> XMPPClientID {
        guard let clientID = accountClients[account] else {
            throw XMPPError.from(code: AXC_ERROR_NOT_FOUND)
        }
        return clientID
    }

    func requiredClientPointer(for clientID: XMPPClientID) throws -> OpaquePointer {
        guard let client = clients[clientID]?.pointer else {
            throw XMPPError.from(code: AXC_ERROR_NOT_FOUND)
        }
        return client
    }

    func chatSnapshot(clientID: XMPPClientID) throws -> ChatSnapshot {
        let client = try requiredClientPointer(for: clientID)
        var pointer: OpaquePointer?
        try checkXMPP(axc_client_chat_snapshot(client, &pointer))
        guard let pointer else {
            throw XMPPError.from(code: AXC_ERROR_INTERNAL)
        }
        defer { axc_chat_snapshot_free(pointer) }

        var items: [ChatSummarySnapshot] = []
        items.reserveCapacity(axc_chat_snapshot_count(pointer))
        for index in 0..<axc_chat_snapshot_count(pointer) {
            guard
                let item = axc_chat_snapshot_item_at(pointer, index),
                let peerValue = string(item.pointee.peer_jid),
                let peerJID = try? BareJID(peerValue)
            else {
                continue
            }

            items.append(ChatSummarySnapshot(
                peerJID: peerJID,
                lastLocalID: string(item.pointee.last_local_id) ?? "",
                preview: string(item.pointee.preview),
                previewTruncated: item.pointee.preview_truncated,
                timestamp: item.pointee.timestamp,
                archiveSequence: item.pointee.archive_sequence,
                direction: MessageDirection(item.pointee.direction),
                delivery: MessageDeliveryState(item.pointee.delivery_state),
                encryption: MessageEncryptionState(item.pointee.encryption_state),
                unreadCount: item.pointee.unread_count
            ))
        }

        return ChatSnapshot(
            revision: axc_chat_snapshot_revision(pointer),
            items: items.sorted { lhs, rhs in
                if lhs.timestamp != rhs.timestamp {
                    return lhs.timestamp > rhs.timestamp
                }
                return lhs.peerJID < rhs.peerJID
            }
        )
    }

    func rosterSnapshot(clientID: XMPPClientID) throws -> RosterSnapshot {
        let client = try requiredClientPointer(for: clientID)
        var pointer: OpaquePointer?
        try checkXMPP(axc_client_roster_snapshot(client, &pointer))
        guard let pointer else {
            throw XMPPError.from(code: AXC_ERROR_INTERNAL)
        }
        defer { axc_roster_snapshot_free(pointer) }

        var items: [RosterContactSnapshot] = []
        items.reserveCapacity(axc_roster_snapshot_count(pointer))
        for index in 0..<axc_roster_snapshot_count(pointer) {
            guard
                let item = axc_roster_snapshot_item_at(pointer, index),
                let jidValue = string(item.pointee.jid),
                let jid = try? BareJID(jidValue)
            else {
                continue
            }

            var groups: [String] = []
            groups.reserveCapacity(item.pointee.group_count)
            if let groupPointers = item.pointee.groups {
                for groupIndex in 0..<item.pointee.group_count {
                    if let value = string(groupPointers[groupIndex]) {
                        groups.append(value)
                    }
                }
            }

            items.append(RosterContactSnapshot(
                jid: jid,
                name: string(item.pointee.name),
                subscription: rosterSubscription(item.pointee.subscription),
                ask: rosterAsk(item.pointee.ask),
                approved: item.pointee.approved,
                groups: groups
            ))
        }

        return RosterSnapshot(
            revision: axc_roster_snapshot_revision(pointer),
            version: string(axc_roster_snapshot_version(pointer)),
            items: items.sorted()
        )
    }

    func presenceSnapshot(clientID: XMPPClientID) throws -> PresenceRosterSnapshot {
        let client = try requiredClientPointer(for: clientID)
        var pointer: OpaquePointer?
        try checkXMPP(axc_client_presence_snapshot(client, &pointer))
        guard let pointer else {
            throw XMPPError.from(code: AXC_ERROR_INTERNAL)
        }
        defer { axc_presence_snapshot_free(pointer) }

        let totalResourceCount = axc_presence_snapshot_resource_count(pointer)
        var contacts: [PresenceContactSnapshot] = []
        contacts.reserveCapacity(axc_presence_snapshot_contact_count(pointer))

        for index in 0..<axc_presence_snapshot_contact_count(pointer) {
            guard
                let contact = axc_presence_snapshot_contact_at(pointer, index),
                let jidValue = string(contact.pointee.jid),
                let jid = try? BareJID(jidValue)
            else {
                continue
            }

            let start = min(contact.pointee.resource_offset, totalResourceCount)
            let end = min(start + contact.pointee.resource_count, totalResourceCount)
            var resources: [PresenceResourceSnapshot] = []
            resources.reserveCapacity(end - start)
            for resourceIndex in start..<end {
                guard let resource = axc_presence_snapshot_resource_at(pointer, resourceIndex) else {
                    continue
                }
                resources.append(PresenceResourceSnapshot(
                    fullJID: string(resource.pointee.full_jid) ?? "",
                    resource: string(resource.pointee.resource) ?? "",
                    show: presenceShow(resource.pointee.show),
                    status: string(resource.pointee.status),
                    priority: Int(resource.pointee.priority),
                    capabilitiesNode: string(resource.pointee.caps_node),
                    capabilitiesVersion: string(resource.pointee.caps_ver),
                    capabilitiesHash: string(resource.pointee.caps_hash),
                    updatedAt: Date(timeIntervalSince1970: TimeInterval(resource.pointee.updated_at))
                ))
            }

            contacts.append(PresenceContactSnapshot(
                jid: jid,
                selectedFullJID: string(contact.pointee.selected_full_jid),
                show: presenceShow(contact.pointee.show),
                status: string(contact.pointee.status),
                priority: Int(contact.pointee.priority),
                resources: resources,
                updatedAt: Date(timeIntervalSince1970: TimeInterval(contact.pointee.updated_at))
            ))
        }

        return PresenceRosterSnapshot(
            revision: axc_presence_snapshot_revision(pointer),
            contacts: contacts
        )
    }

    func avatarSnapshot(jid: BareJID, clientID: XMPPClientID) throws -> AvatarSnapshot? {
        let client = try requiredClientPointer(for: clientID)
        var pointer: OpaquePointer?
        let result = jid.rawValue.withCString { jidPointer in
            axc_client_avatar_snapshot(client, jidPointer, &pointer)
        }
        if result == AXC_ERROR_NOT_FOUND {
            return nil
        }
        try checkXMPP(result)
        guard let pointer else {
            throw XMPPError.from(code: AXC_ERROR_INTERNAL)
        }
        defer { axc_avatar_snapshot_free(pointer) }
        guard let item = axc_avatar_snapshot_item(pointer) else { return nil }

        let data = item.pointee.data.map { pointer in
            Data(bytes: pointer, count: item.pointee.data_length)
        } ?? Data()
        return AvatarSnapshot(
            jid: jid,
            hash: string(item.pointee.hash),
            mimeType: string(item.pointee.mime),
            source: avatarSource(item.pointee.source),
            byteCount: Int(item.pointee.bytes),
            width: UInt32(item.pointee.width),
            height: UInt32(item.pointee.height),
            data: data
        )
    }

    func vCardSnapshot(jid: BareJID, clientID: XMPPClientID) throws -> VCardSnapshot? {
        let client = try requiredClientPointer(for: clientID)
        var pointer: OpaquePointer?
        let result = jid.rawValue.withCString { jidPointer in
            axc_client_vcard_snapshot(client, jidPointer, &pointer)
        }
        if result == AXC_ERROR_NOT_FOUND {
            return nil
        }
        try checkXMPP(result)
        guard let pointer else {
            throw XMPPError.from(code: AXC_ERROR_INTERNAL)
        }
        defer { axc_vcard_snapshot_free(pointer) }
        guard let item = axc_vcard_snapshot_item(pointer) else { return nil }

        return VCardSnapshot(
            jid: jid,
            fullName: string(item.pointee.full_name),
            nickname: string(item.pointee.nickname)
        )
    }

    func bookmarkSnapshots(clientID: XMPPClientID) throws -> [BookmarkSnapshot] {
        let client = try requiredClientPointer(for: clientID)
        var pointer: OpaquePointer?
        try checkXMPP(axc_client_bookmarks_snapshot(client, &pointer))
        guard let pointer else {
            throw XMPPError.from(code: AXC_ERROR_INTERNAL)
        }
        defer { axc_bookmarks_snapshot_free(pointer) }

        var snapshots: [BookmarkSnapshot] = []
        snapshots.reserveCapacity(axc_bookmarks_snapshot_count(pointer))
        for index in 0..<axc_bookmarks_snapshot_count(pointer) {
            guard let itemPointer = axc_bookmarks_snapshot_item(pointer, index) else {
                continue
            }
            var item = itemPointer.pointee
            let roomValue = fixedString(&item.room_jid, capacity: MemoryLayout.size(ofValue: item.room_jid))
            guard let roomJID = try? BareJID(roomValue) else { continue }

            snapshots.append(BookmarkSnapshot(
                roomJID: roomJID,
                name: item.has_name
                    ? fixedString(&item.name, capacity: Int(AXC_BOOKMARKS_NAME_MAX + 1))
                    : nil,
                autojoin: item.autojoin,
                nick: item.has_nick
                    ? fixedString(&item.nick, capacity: Int(AXC_BOOKMARKS_NICK_MAX + 1))
                    : nil,
                password: item.has_password
                    ? fixedString(&item.password, capacity: Int(AXC_BOOKMARKS_PASSWORD_MAX + 1))
                    : nil,
                extensionsXML: string(axc_bookmark_item_extensions_xml(itemPointer))
            ))
        }
        return snapshots.sorted { $0.roomJID < $1.roomJID }
    }

    func omemoDialogSnapshot(jid: BareJID, clientID: XMPPClientID) throws -> OMEMODialogSnapshot {
        let client = try requiredClientPointer(for: clientID)
        let jidCString = try TemporaryCString(jid.rawValue)
        var pointer: OpaquePointer?
        try checkXMPP(axc_client_omemo_dialog_snapshot(client, jidCString.constPointer, &pointer))
        guard let pointer else {
            throw XMPPError.from(code: AXC_ERROR_INTERNAL)
        }
        defer { axc_omemo_dialog_snapshot_free(pointer) }

        return OMEMODialogSnapshot(
            jid: jid,
            revision: axc_omemo_dialog_snapshot_revision(pointer),
            status: OMEMODialogStatus(axc_omemo_dialog_snapshot_status(pointer)),
            trustedCount: axc_omemo_dialog_snapshot_trusted_count(pointer),
            unknownCount: axc_omemo_dialog_snapshot_unknown_count(pointer),
            distrustedCount: axc_omemo_dialog_snapshot_distrusted_count(pointer),
            missingBundleCount: axc_omemo_dialog_snapshot_missing_bundle_count(pointer),
            effectiveProtocol: OMEMOProtocol(axc_omemo_dialog_snapshot_effective_protocol(pointer)),
            effectivePolicy: OMEMOPolicy(axc_omemo_dialog_snapshot_effective_policy(pointer)),
            lastError: string(axc_omemo_dialog_snapshot_last_error(pointer))
        )
    }

    func omemoIdentitySnapshots(jid: BareJID, clientID: XMPPClientID) throws -> [OMEMOIdentitySnapshot] {
        let client = try requiredClientPointer(for: clientID)
        let jidCString = try TemporaryCString(jid.rawValue)
        var pointer: OpaquePointer?
        try checkXMPP(axc_client_omemo_identity_snapshot(client, jidCString.constPointer, &pointer))
        guard let pointer else {
            throw XMPPError.from(code: AXC_ERROR_INTERNAL)
        }
        defer { axc_omemo_identity_snapshot_free(pointer) }

        var snapshots: [OMEMOIdentitySnapshot] = []
        snapshots.reserveCapacity(axc_omemo_identity_snapshot_count(pointer))
        for index in 0..<axc_omemo_identity_snapshot_count(pointer) {
            guard let itemPointer = axc_omemo_identity_snapshot_item_at(pointer, index) else {
                continue
            }
            var item = itemPointer.pointee
            let jidValue = fixedString(&item.jid, capacity: MemoryLayout.size(ofValue: item.jid))
            let fingerprint = fixedString(
                &item.fingerprint,
                capacity: MemoryLayout.size(ofValue: item.fingerprint)
            )
            guard let identityJID = try? BareJID(jidValue) else { continue }
            snapshots.append(OMEMOIdentitySnapshot(
                jid: identityJID,
                protocol: OMEMOProtocol(item.protocol),
                deviceID: item.device_id,
                trust: OMEMOTrust(item.trust),
                fingerprint: fingerprint
            ))
        }
        return snapshots.sorted {
            if $0.protocol != $1.protocol {
                return $0.protocol.sortOrder < $1.protocol.sortOrder
            }
            return $0.deviceID < $1.deviceID
        }
    }

    func fixedString<T>(_ value: inout T, capacity: Int) -> String {
        withUnsafePointer(to: &value) { pointer in
            pointer.withMemoryRebound(to: CChar.self, capacity: capacity) {
                String(cString: $0)
            }
        }
    }

    func rosterSubscription(_ value: axc_roster_subscription_t) -> RosterSubscription {
        if value == AXC_ROSTER_SUBSCRIPTION_TO {
            return .to
        }
        if value == AXC_ROSTER_SUBSCRIPTION_FROM {
            return .from
        }
        if value == AXC_ROSTER_SUBSCRIPTION_BOTH {
            return .both
        }
        return .none
    }

    func rosterAsk(_ value: axc_roster_ask_t) -> RosterAsk {
        value == AXC_ROSTER_ASK_SUBSCRIBE ? .subscribe : .none
    }

    func presenceShow(_ value: axc_presence_show_t) -> PresenceShow {
        if value == AXC_PRESENCE_SHOW_CHAT {
            return .chat
        }
        if value == AXC_PRESENCE_SHOW_AWAY {
            return .away
        }
        if value == AXC_PRESENCE_SHOW_XA {
            return .extendedAway
        }
        if value == AXC_PRESENCE_SHOW_DND {
            return .doNotDisturb
        }
        return .available
    }

    func avatarSource(_ value: axc_avatar_source_t) -> AvatarSnapshot.Source {
        if value == AXC_AVATAR_SOURCE_PEP {
            return .pep
        }
        if value == AXC_AVATAR_SOURCE_VCARD {
            return .vCard
        }
        return .unknown
    }
}
