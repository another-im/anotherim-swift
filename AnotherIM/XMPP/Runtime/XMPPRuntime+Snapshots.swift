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

    func nickSnapshot(for jid: BareJID, account: BareJID) throws -> NickSnapshot? {
        try nickSnapshot(jid: jid, clientID: requiredClientID(for: account))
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

    func blockingSnapshot(for account: BareJID) throws -> BlockingSnapshot {
        try blockingSnapshot(clientID: requiredClientID(for: account))
    }

    func serverCapabilitiesSnapshot(for account: BareJID) throws -> ServerCapabilitiesSnapshot {
        try serverCapabilitiesSnapshot(clientID: requiredClientID(for: account))
    }

    func serverEndpointSnapshot(for account: BareJID) throws -> ServerEndpointSnapshot {
        try serverEndpointSnapshot(clientID: requiredClientID(for: account))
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

    func requiredClientID(for account: BareJID) throws -> XMPPClientID {
        guard let clientID = accountClients[account] else {
            throw XMPPError.from(code: AXC_STATUS_NOT_FOUND)
        }
        return clientID
    }

    func requiredClientPointer(for clientID: XMPPClientID) throws -> OpaquePointer {
        guard let client = clients[clientID]?.pointer else {
            throw XMPPError.from(code: AXC_STATUS_NOT_FOUND)
        }
        return client
    }
}

extension XMPPRuntime {
    func snapshotEvents(
        for hint: XMPPSnapshotHint,
        clientID: XMPPClientID,
        account: BareJID?,
        sequence: UInt64
    ) throws -> [XMPPEvent] {
        switch hint {
        case .chats:
            return [XMPPEvent(
                clientID: clientID,
                account: account,
                sequence: sequence,
                kind: .chatsChanged(try chatSnapshot(clientID: clientID))
            )]

        case .roster:
            return [XMPPEvent(
                clientID: clientID,
                account: account,
                sequence: sequence,
                kind: .rosterChanged(try rosterSnapshot(clientID: clientID))
            )]

        case .presence:
            let snapshot = try presenceSnapshot(clientID: clientID)
            var events = [XMPPEvent(
                clientID: clientID,
                account: account,
                sequence: sequence,
                kind: .presenceChanged(snapshot)
            )]
            for contact in snapshot.contacts where contact.pendingInboundSubscription {
                events.append(XMPPEvent(
                    clientID: clientID,
                    account: account,
                    sequence: sequence,
                    kind: .subscriptionRequest(contact.jid)
                ))
            }
            return events

        case .nick(let jid):
            return [XMPPEvent(
                clientID: clientID,
                account: account,
                sequence: sequence,
                kind: .nickChanged(
                    try nickSnapshot(jid: jid, clientID: clientID)
                        ?? NickSnapshot(jid: jid, value: nil)
                )
            )]

        case .avatar(let jid):
            return [XMPPEvent(
                clientID: clientID,
                account: account,
                sequence: sequence,
                kind: .avatarChanged(
                    jid: jid,
                    avatar: try avatarSnapshot(jid: jid, clientID: clientID)
                )
            )]

        case .vCard(let jid):
            return [XMPPEvent(
                clientID: clientID,
                account: account,
                sequence: sequence,
                kind: .vCardChanged(
                    jid: jid,
                    vCard: try vCardSnapshot(jid: jid, clientID: clientID)
                )
            )]

        case .bookmarks:
            return [XMPPEvent(
                clientID: clientID,
                account: account,
                sequence: sequence,
                kind: .bookmarksChanged(try bookmarkSnapshots(clientID: clientID))
            )]

        case .omemoDialog(let jid):
            return [XMPPEvent(
                clientID: clientID,
                account: account,
                sequence: sequence,
                kind: .omemoDialogChanged(try omemoDialogSnapshot(jid: jid, clientID: clientID))
            )]

        case .omemoIdentities(let jid):
            return [XMPPEvent(
                clientID: clientID,
                account: account,
                sequence: sequence,
                kind: .omemoIdentitiesChanged(
                    jid: jid,
                    identities: try omemoIdentitySnapshots(jid: jid, clientID: clientID)
                )
            )]

        case .registration:
            guard let eventKind = try registrationEventKind(clientID: clientID) else { return [] }
            return [XMPPEvent(
                clientID: clientID,
                account: account,
                sequence: sequence,
                kind: eventKind
            )]
        }
    }
}

extension XMPPRuntime {
    func blockingSnapshot(clientID: XMPPClientID) throws -> BlockingSnapshot {
        let client = try requiredClientPointer(for: clientID)
        var pointer: OpaquePointer?
        try checkXMPP(axc_client_blocking_snapshot(client, &pointer))
        guard let snapshot = pointer else {
            throw XMPPError.from(code: AXC_STATUS_INTERNAL)
        }
        defer {
            var pointer: OpaquePointer? = snapshot
            axc_blocking_snapshot_free(&pointer)
        }

        let support: BlockingSupport = switch axc_blocking_snapshot_support(snapshot) {
        case AXC_BLOCKING_SNAPSHOT_UNSUPPORTED: .unsupported
        case AXC_BLOCKING_SNAPSHOT_SUPPORTED: .supported
        default: .unknown
        }
        let status = axc_blocking_snapshot_status(snapshot)
        let values = (0 ..< axc_blocking_snapshot_count(snapshot))
            .compactMap { string(axc_blocking_snapshot_item_at(snapshot, $0)) }
            .sorted()
        return BlockingSnapshot(
            support: support,
            ready: axc_blocking_snapshot_ready(snapshot),
            pending: axc_blocking_snapshot_pending(snapshot),
            error: status == AXC_STATUS_OK ? nil : XMPPError.from(code: status),
            jids: values
        )
    }

    func serverCapabilitiesSnapshot(clientID: XMPPClientID) throws -> ServerCapabilitiesSnapshot {
        let client = try requiredClientPointer(for: clientID)
        var pointer: OpaquePointer?
        try checkXMPP(axc_client_server_capabilities_snapshot(client, &pointer))
        guard let snapshot = pointer else {
            throw XMPPError.from(code: AXC_STATUS_INTERNAL)
        }
        defer {
            var pointer: OpaquePointer? = snapshot
            axc_server_capabilities_snapshot_free(&pointer)
        }

        let status = axc_server_capabilities_snapshot_status(snapshot)
        var identities: [ServerIdentitySnapshot] = []
        identities.reserveCapacity(axc_server_capabilities_snapshot_identity_count(snapshot))
        for index in 0 ..< axc_server_capabilities_snapshot_identity_count(snapshot) {
            var identity = axc_server_identity_snapshot_t()
            guard axc_server_capabilities_snapshot_identity_at(snapshot, index, &identity) else {
                continue
            }
            guard let category = string(identity.category), let type = string(identity.type) else {
                continue
            }
            identities.append(ServerIdentitySnapshot(
                category: category,
                type: type,
                name: string(identity.name),
                language: string(identity.language)
            ))
        }
        let values = (0 ..< axc_server_capabilities_snapshot_count(snapshot))
            .compactMap { string(axc_server_capabilities_snapshot_feature_at(snapshot, $0)) }
            .sorted()
        return ServerCapabilitiesSnapshot(
            ready: axc_server_capabilities_snapshot_ready(snapshot),
            pending: axc_server_capabilities_snapshot_pending(snapshot),
            error: status == AXC_STATUS_OK ? nil : XMPPError.from(code: status),
            identities: identities,
            features: values
        )
    }

    func serverEndpointSnapshot(clientID: XMPPClientID) throws -> ServerEndpointSnapshot {
        let client = try requiredClientPointer(for: clientID)
        var endpoint = axc_client_endpoint_t()
        try checkXMPP(axc_client_endpoint_snapshot(client, &endpoint))
        var host = endpoint.host
        let capacity = MemoryLayout.size(ofValue: host)
        let hostValue = withUnsafePointer(to: &host) { pointer in
            pointer.withMemoryRebound(to: CChar.self, capacity: capacity) {
                String(cString: $0)
            }
        }
        return ServerEndpointSnapshot(
            host: hostValue,
            port: endpoint.port,
            tlsMode: endpoint.tls_mode == AXC_CERTIFICATE_TLS_DIRECT ? .directTLS : .startTLS
        )
    }
}

extension XMPPRuntime {
    func chatSnapshot(clientID: XMPPClientID) throws -> ChatSnapshot {
        let client = try requiredClientPointer(for: clientID)
        var pointer: OpaquePointer?
        try checkXMPP(axc_client_chat_snapshot(client, &pointer))
        guard let snapshot = pointer else {
            throw XMPPError.from(code: AXC_STATUS_INTERNAL)
        }
        defer {
            var pointer: OpaquePointer? = snapshot
            axc_chat_snapshot_free(&pointer)
        }

        var items: [ChatSummarySnapshot] = []
        items.reserveCapacity(axc_chat_snapshot_count(snapshot))
        for index in 0 ..< axc_chat_snapshot_count(snapshot) {
            guard
                let item = axc_chat_snapshot_item_at(snapshot, index),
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
                delivery: MessageDeliveryState(item.pointee.delivery),
                displayed: item.pointee.displayed,
                encryption: MessageEncryptionState(item.pointee.encryption),
                unreadCount: UInt64(item.pointee.unread_count)
            ))
        }
        return ChatSnapshot(revision: 0, items: items)
    }

    func rosterSnapshot(clientID: XMPPClientID) throws -> RosterSnapshot {
        let client = try requiredClientPointer(for: clientID)
        var pointer: OpaquePointer?
        try checkXMPP(axc_client_roster_snapshot(client, &pointer))
        guard let snapshot = pointer else {
            throw XMPPError.from(code: AXC_STATUS_INTERNAL)
        }
        defer {
            var pointer: OpaquePointer? = snapshot
            axc_roster_snapshot_free(&pointer)
        }

        var items: [RosterContactSnapshot] = []
        items.reserveCapacity(axc_roster_snapshot_count(snapshot))
        for index in 0 ..< axc_roster_snapshot_count(snapshot) {
            guard
                let item = axc_roster_snapshot_item_at(snapshot, index),
                let jidValue = string(item.pointee.jid),
                let jid = try? BareJID(jidValue)
            else {
                continue
            }
            var groups: [String] = []
            for groupIndex in 0 ..< item.pointee.group_count {
                if let group = string(axc_roster_snapshot_group_at(snapshot, index, groupIndex)) {
                    groups.append(group)
                }
            }
            items.append(RosterContactSnapshot(
                jid: jid,
                name: string(item.pointee.name),
                subscription: rosterSubscription(item.pointee.subscription),
                ask: item.pointee.pending_out ? .subscribe : .none,
                approved: item.pointee.approved,
                groups: groups
            ))
        }
        return RosterSnapshot(
            revision: 0,
            version: string(axc_roster_snapshot_version(snapshot)),
            items: items.sorted()
        )
    }

    func presenceSnapshot(clientID: XMPPClientID) throws -> PresenceRosterSnapshot {
        let client = try requiredClientPointer(for: clientID)
        var pointer: OpaquePointer?
        try checkXMPP(axc_client_presence_snapshot(client, &pointer))
        guard let snapshot = pointer else {
            throw XMPPError.from(code: AXC_STATUS_INTERNAL)
        }
        defer {
            var pointer: OpaquePointer? = snapshot
            axc_presence_snapshot_free(&pointer)
        }

        var contacts: [PresenceContactSnapshot] = []
        contacts.reserveCapacity(axc_presence_snapshot_count(snapshot))
        for index in 0 ..< axc_presence_snapshot_count(snapshot) {
            guard
                let contact = axc_presence_snapshot_contact_at(snapshot, index),
                let jidValue = string(contact.pointee.jid),
                let jid = try? BareJID(jidValue)
            else {
                continue
            }
            var resources: [PresenceResourceSnapshot] = []
            resources.reserveCapacity(contact.pointee.resource_count)
            for resourceIndex in 0 ..< contact.pointee.resource_count {
                guard let resource = axc_presence_snapshot_resource_at(snapshot, index, resourceIndex) else {
                    continue
                }
                resources.append(PresenceResourceSnapshot(
                    fullJID: string(resource.pointee.full_jid) ?? "",
                    resource: string(resource.pointee.resource) ?? "",
                    show: presenceShow(resource.pointee.show),
                    status: string(resource.pointee.status),
                    priority: Int(resource.pointee.priority),
                    capabilitiesNode: nil,
                    capabilitiesVersion: nil,
                    capabilitiesHash: nil,
                    updatedAt: Date()
                ))
            }
            contacts.append(PresenceContactSnapshot(
                jid: jid,
                selectedFullJID: string(contact.pointee.selected_full_jid),
                show: presenceShow(contact.pointee.show),
                status: string(contact.pointee.status),
                priority: Int(contact.pointee.priority),
                resources: resources,
                pendingInboundSubscription: contact.pointee.pending_inbound_subscription,
                pendingOutboundSubscription: contact.pointee.pending_outbound_subscription,
                updatedAt: Date()
            ))
        }
        return PresenceRosterSnapshot(revision: 0, contacts: contacts)
    }

    func nickSnapshot(jid: BareJID, clientID: XMPPClientID) throws -> NickSnapshot? {
        let client = try requiredClientPointer(for: clientID)
        var pointer: OpaquePointer?
        let result = jid.rawValue.withCString { jidPointer in
            axc_client_nick_snapshot(client, jidPointer, &pointer)
        }
        if result == AXC_STATUS_NOT_FOUND {
            return nil
        }
        try checkXMPP(result)
        guard let snapshot = pointer else {
            throw XMPPError.from(code: AXC_STATUS_INTERNAL)
        }
        defer {
            var pointer: OpaquePointer? = snapshot
            axc_nick_snapshot_free(&pointer)
        }
        return NickSnapshot(
            jid: jid,
            value: string(axc_nick_snapshot_nickname(snapshot))
        )
    }

    func avatarSnapshot(jid: BareJID, clientID: XMPPClientID) throws -> AvatarSnapshot? {
        let client = try requiredClientPointer(for: clientID)
        var pointer: OpaquePointer?
        let result = jid.rawValue.withCString { jidPointer in
            axc_client_avatar_snapshot(client, jidPointer, &pointer)
        }
        if result == AXC_STATUS_NOT_FOUND {
            return nil
        }
        try checkXMPP(result)
        guard let snapshot = pointer else {
            throw XMPPError.from(code: AXC_STATUS_INTERNAL)
        }
        defer {
            var pointer: OpaquePointer? = snapshot
            axc_avatar_snapshot_free(&pointer)
        }
        let length = axc_avatar_snapshot_data_length(snapshot)
        let data = axc_avatar_snapshot_data(snapshot).map { Data(bytes: $0, count: length) } ?? Data()
        return AvatarSnapshot(
            jid: jid,
            hash: string(axc_avatar_snapshot_identifier(snapshot)),
            mimeType: string(axc_avatar_snapshot_mime(snapshot)),
            source: .unknown,
            byteCount: length,
            width: UInt32(axc_avatar_snapshot_width(snapshot)),
            height: UInt32(axc_avatar_snapshot_height(snapshot)),
            data: data
        )
    }

    func vCardSnapshot(jid: BareJID, clientID: XMPPClientID) throws -> VCardSnapshot? {
        let client = try requiredClientPointer(for: clientID)
        var pointer: OpaquePointer?
        let result = jid.rawValue.withCString { jidPointer in
            axc_client_vcard_snapshot(client, jidPointer, &pointer)
        }
        if result == AXC_STATUS_NOT_FOUND {
            return nil
        }
        try checkXMPP(result)
        guard let snapshot = pointer else {
            throw XMPPError.from(code: AXC_STATUS_INTERNAL)
        }
        defer {
            var pointer: OpaquePointer? = snapshot
            axc_vcard_snapshot_free(&pointer)
        }
        return VCardSnapshot(
            jid: jid,
            fullName: string(axc_vcard_snapshot_full_name(snapshot)),
            nickname: string(axc_vcard_snapshot_nickname(snapshot))
        )
    }

    func bookmarkSnapshots(clientID: XMPPClientID) throws -> [BookmarkSnapshot] {
        let client = try requiredClientPointer(for: clientID)
        var pointer: OpaquePointer?
        try checkXMPP(axc_client_bookmarks_snapshot(client, &pointer))
        guard let snapshot = pointer else {
            throw XMPPError.from(code: AXC_STATUS_INTERNAL)
        }
        defer {
            var pointer: OpaquePointer? = snapshot
            axc_bookmarks_snapshot_free(&pointer)
        }

        var items: [BookmarkSnapshot] = []
        items.reserveCapacity(axc_bookmarks_snapshot_count(snapshot))
        for index in 0 ..< axc_bookmarks_snapshot_count(snapshot) {
            guard
                let item = axc_bookmarks_snapshot_item_at(snapshot, index),
                let roomValue = string(item.pointee.room_jid),
                let roomJID = try? BareJID(roomValue)
            else {
                continue
            }
            items.append(BookmarkSnapshot(
                roomJID: roomJID,
                name: string(item.pointee.name),
                autojoin: item.pointee.autojoin,
                nick: string(item.pointee.nick),
                password: string(item.pointee.password),
                extensionsXML: string(item.pointee.extensions_xml)
            ))
        }
        return items.sorted { $0.roomJID < $1.roomJID }
    }

    func omemoDialogSnapshot(jid: BareJID, clientID: XMPPClientID) throws -> OMEMODialogSnapshot {
        let client = try requiredClientPointer(for: clientID)
        var pointer: OpaquePointer?
        let result = jid.rawValue.withCString { jidPointer in
            axc_client_omemo_snapshot(client, jidPointer, &pointer)
        }
        try checkXMPP(result)
        guard let snapshot = pointer else {
            throw XMPPError.from(code: AXC_STATUS_INTERNAL)
        }
        defer {
            var pointer: OpaquePointer? = snapshot
            axc_omemo_snapshot_free(&pointer)
        }

        let policy = OMEMOPolicy(axc_omemo_snapshot_policy(snapshot))
        var trustedCount = 0
        var unknownCount = 0
        var distrustedCount = 0
        var missingBundleCount = 0
        var listedLegacy = 0
        var listedV2 = 0
        let count = axc_omemo_snapshot_device_count(snapshot)
        for index in 0 ..< count {
            guard let device = axc_omemo_snapshot_device_at(snapshot, index) else { continue }
            if device.pointee.listed {
                if device.pointee.profile == AXC_OMEMO_PUBLIC_PROFILE_V2 {
                    listedV2 += 1
                } else if device.pointee.profile == AXC_OMEMO_PUBLIC_PROFILE_LEGACY {
                    listedLegacy += 1
                }
            }
            if device.pointee.listed && !device.pointee.identity_present {
                missingBundleCount += 1
            }
            switch device.pointee.trust {
            case AXC_OMEMO_TRUST_TRUSTED, AXC_OMEMO_TRUST_BLIND_TRUSTED, AXC_OMEMO_TRUST_SELF_TOFU:
                trustedCount += 1

            case AXC_OMEMO_TRUST_DISTRUSTED:
                distrustedCount += 1

            default:
                unknownCount += 1
            }
        }

        let devicesKnown = axc_omemo_snapshot_devices_known(snapshot, AXC_OMEMO_PUBLIC_PROFILE_V2)
            || axc_omemo_snapshot_devices_known(snapshot, AXC_OMEMO_PUBLIC_PROFILE_LEGACY)
        let effectiveProfile: axc_omemo_public_profile_t = if listedV2 > 0 {
            AXC_OMEMO_PUBLIC_PROFILE_V2
        } else if listedLegacy > 0 {
            AXC_OMEMO_PUBLIC_PROFILE_LEGACY
        } else {
            AXC_OMEMO_PUBLIC_PROFILE_NONE
        }
        let effectiveProtocol = OMEMOProtocol(effectiveProfile)
        let effectiveState = axc_omemo_snapshot_effective_state(snapshot, effectiveProfile)
        let blockingOwnDeviceCount = Int(axc_omemo_snapshot_blocking_own_device_count(
            snapshot,
            effectiveProfile
        ))
        let blockingPeerDeviceCount = Int(axc_omemo_snapshot_blocking_peer_device_count(
            snapshot,
            effectiveProfile
        ))
        let trustBlockingOwnDeviceCount = Int(axc_omemo_snapshot_trust_blocking_own_device_count(
            snapshot,
            effectiveProfile
        ))
        let trustBlockingPeerDeviceCount = Int(axc_omemo_snapshot_trust_blocking_peer_device_count(
            snapshot,
            effectiveProfile
        ))
        let pendingOwnDeviceCount = Int(axc_omemo_snapshot_pending_own_device_count(
            snapshot,
            effectiveProfile
        ))
        let pendingPeerDeviceCount = Int(axc_omemo_snapshot_pending_peer_device_count(
            snapshot,
            effectiveProfile
        ))
        let readinessActive = axc_omemo_snapshot_readiness_active(snapshot, effectiveProfile)
        let hasTrustBlockers = trustBlockingOwnDeviceCount > 0 || trustBlockingPeerDeviceCount > 0
        let status: OMEMODialogStatus
        if policy == .plaintext {
            status = .disabled
        } else if policy == .blocked {
            status = .blocked
        } else if !devicesKnown {
            status = .discoveringDevices
        } else if effectiveProfile == AXC_OMEMO_PUBLIC_PROFILE_NONE {
            status = .noDevices
        } else if hasTrustBlockers {
            status = .untrustedIdentity
        } else {
            switch effectiveState {
            case AXC_OMEMO_EFFECTIVE_READY:
                status = effectiveProtocol == .omemo2 ? .readyOMEMO2 : .readyOMEMO1

            case AXC_OMEMO_EFFECTIVE_PENDING:
                status = .fetchingBundles

            case AXC_OMEMO_EFFECTIVE_UNTRUSTED:
                status = .untrustedIdentity

            default:
                status = .failed
            }
        }

        return OMEMODialogSnapshot(
            jid: jid,
            revision: 0,
            status: status,
            trustedCount: trustedCount,
            unknownCount: unknownCount,
            distrustedCount: distrustedCount,
            missingBundleCount: missingBundleCount,
            blockingOwnDeviceCount: blockingOwnDeviceCount,
            blockingPeerDeviceCount: blockingPeerDeviceCount,
            trustBlockingOwnDeviceCount: trustBlockingOwnDeviceCount,
            trustBlockingPeerDeviceCount: trustBlockingPeerDeviceCount,
            pendingOwnDeviceCount: pendingOwnDeviceCount,
            pendingPeerDeviceCount: pendingPeerDeviceCount,
            readinessActive: readinessActive,
            effectiveProtocol: effectiveProtocol,
            effectivePolicy: policy,
            policyReason: string(axc_omemo_snapshot_policy_reason(snapshot))
        )
    }

    func omemoIdentitySnapshots(jid: BareJID, clientID: XMPPClientID) throws -> [OMEMOIdentitySnapshot] {
        let client = try requiredClientPointer(for: clientID)
        var pointer: OpaquePointer?
        try checkXMPP(jid.rawValue.withCString { jidPointer in
            axc_client_omemo_snapshot(client, jidPointer, &pointer)
        })
        guard let snapshot = pointer else {
            throw XMPPError.from(code: AXC_STATUS_INTERNAL)
        }
        defer {
            var pointer: OpaquePointer? = snapshot
            axc_omemo_snapshot_free(&pointer)
        }

        var identities: [OMEMOIdentitySnapshot] = []
        for index in 0 ..< axc_omemo_snapshot_device_count(snapshot) {
            guard let item = axc_omemo_snapshot_device_at(snapshot, index) else { continue }
            guard item.pointee.identity_present else { continue }
            guard let fingerprint = string(item.pointee.fingerprint) else { continue }
            guard let jidValue = string(item.pointee.jid), let identityJID = try? BareJID(jidValue) else {
                continue
            }
            let identityProtocol = OMEMOProtocol(item.pointee.profile)
            let normalizedFingerprint = identityProtocol == .omemo1
                && fingerprint.count == 66
                && fingerprint.hasPrefix("05")
                ? String(fingerprint.dropFirst(2))
                : fingerprint
            identities.append(OMEMOIdentitySnapshot(
                jid: identityJID,
                protocol: identityProtocol,
                deviceID: item.pointee.device_id,
                trust: OMEMOTrust(item.pointee.trust),
                currentDevice: item.pointee.current_device,
                fingerprint: normalizedFingerprint
            ))
        }
        return identities.sorted {
            if $0.protocol != $1.protocol {
                return $0.protocol.sortOrder < $1.protocol.sortOrder
            }
            return $0.deviceID < $1.deviceID
        }
    }

    func registrationEventKind(clientID: XMPPClientID) throws -> XMPPEventKind? {
        let client = try requiredClientPointer(for: clientID)
        var pointer: OpaquePointer?
        try checkXMPP(axc_client_registration_snapshot(client, &pointer))
        guard let snapshot = pointer else {
            throw XMPPError.from(code: AXC_STATUS_INTERNAL)
        }
        defer {
            var pointer: OpaquePointer? = snapshot
            axc_registration_snapshot_free(&pointer)
        }

        switch axc_registration_snapshot_state(snapshot) {
        case AXC_REGISTRATION_FLOWS:
            return .registrationFlows(registrationFlows(snapshot))
        case AXC_REGISTRATION_CHALLENGE:
            return .registrationChallenge(registrationChallenge(snapshot))
        case AXC_REGISTRATION_SUCCEEDED:
            return .registrationSucceeded(RegistrationSuccess(
                jid: string(axc_registration_snapshot_success_jid(snapshot)),
                username: string(axc_registration_snapshot_success_username(snapshot))
            ))
        case AXC_REGISTRATION_FAILED:
            let status = axc_registration_snapshot_failure_status(snapshot)
            let condition = string(axc_registration_snapshot_failure_condition(snapshot))
            let text = string(axc_registration_snapshot_failure_text(snapshot))
            let detail = [condition, text]
                .compactMap { $0 }
                .filter { !$0.isEmpty }
                .joined(separator: ": ")
            return .registrationFailed(XMPPError.from(
                code: status == AXC_STATUS_OK ? AXC_STATUS_CONSTRAINT : status,
                detail: detail.isEmpty ? nil : detail
            ))
        case AXC_REGISTRATION_CANCELLED:
            return nil
        default:
            return nil
        }
    }

    func registrationFlows(_ snapshot: OpaquePointer) -> [RegistrationFlow] {
        var flows: [RegistrationFlow] = []
        for flowIndex in 0 ..< axc_registration_snapshot_flow_count(snapshot) {
            guard
                let flow = axc_registration_snapshot_flow_at(snapshot, flowIndex),
                let identifier = string(flow.pointee.identifier)
            else {
                continue
            }
            let challengeTypes: [String] = (0 ..< flow.pointee.challenge_count).compactMap {
                challengeIndex in
                guard let pointer = flow.pointee.challenge_types else { return nil }
                return string(pointer[challengeIndex])
            }
            flows.append(RegistrationFlow(identifier: identifier, challengeTypes: challengeTypes))
        }
        return flows
    }

    func registrationChallenge(_ snapshot: OpaquePointer) -> RegistrationChallenge {
        let challengeKind = axc_registration_snapshot_challenge_kind(snapshot)
        let kind: RegistrationChallenge.Kind
        if challengeKind == AXC_REGISTRATION_CHALLENGE_OOB {
            kind = .outOfBand
        } else if challengeKind == AXC_REGISTRATION_CHALLENGE_DATA_FORM
            || challengeKind == AXC_REGISTRATION_CHALLENGE_LEGACY_FIELDS
        {
            kind = .form
        } else {
            kind = .unknown
        }

        let instructions = (0 ..< axc_registration_snapshot_instruction_count(snapshot))
            .compactMap { string(axc_registration_snapshot_instruction_at(snapshot, $0)) }
            .joined(separator: "\n")
        var fields: [RegistrationField] = []
        for index in 0 ..< axc_registration_snapshot_field_count(snapshot) {
            guard let field = axc_registration_snapshot_field_at(snapshot, index) else { continue }
            let values: [String] = (0 ..< field.pointee.value_count).compactMap { valueIndex in
                guard let pointer = field.pointee.values else { return nil }
                return string(pointer[valueIndex])
            }
            var media: [RegistrationMedia] = []
            if let mediaPointer = field.pointee.media {
                for mediaIndex in 0 ..< field.pointee.media_count {
                    let item = mediaPointer[mediaIndex]
                    if let uriPointer = item.uris {
                        for uriIndex in 0 ..< item.uri_count {
                            let uri = uriPointer[uriIndex]
                            let data = uri.data.map { Data(bytes: $0, count: uri.data_length) }
                            media.append(RegistrationMedia(
                                mimeType: string(uri.mime) ?? "application/octet-stream",
                                uri: string(uri.uri) ?? "",
                                data: data
                            ))
                        }
                    }
                }
            }
            var options: [RegistrationOption] = []
            if let optionsPointer = field.pointee.options {
                options.reserveCapacity(field.pointee.option_count)
                for optionIndex in 0 ..< field.pointee.option_count {
                    let option = optionsPointer[optionIndex]
                    guard let value = string(option.value) else { continue }
                    options.append(RegistrationOption(
                        label: string(option.label),
                        value: value
                    ))
                }
            }
            fields.append(RegistrationField(
                variable: string(field.pointee.variable) ?? "",
                type: registrationFieldType(field.pointee.type),
                label: string(field.pointee.label),
                description: string(field.pointee.description),
                required: field.pointee.required,
                hidden: field.pointee.hidden,
                fixed: field.pointee.fixed,
                values: values,
                options: options,
                media: media
            ))
        }
        return RegistrationChallenge(
            kind: kind,
            title: string(axc_registration_snapshot_title(snapshot)),
            instructions: instructions.isEmpty ? nil : instructions,
            outOfBandURL: string(axc_registration_snapshot_oob_url(snapshot)).flatMap(URL.init(string:)),
            outOfBandDescription: string(axc_registration_snapshot_oob_description(snapshot)),
            fields: fields
        )
    }

    func registrationFieldType(_ value: axc_registration_field_type_t) -> String {
        switch value {
        case AXC_REGISTRATION_FIELD_BOOLEAN: "boolean"
        case AXC_REGISTRATION_FIELD_FIXED: "fixed"
        case AXC_REGISTRATION_FIELD_HIDDEN: "hidden"
        case AXC_REGISTRATION_FIELD_JID_MULTI: "jid-multi"
        case AXC_REGISTRATION_FIELD_JID_SINGLE: "jid-single"
        case AXC_REGISTRATION_FIELD_LIST_MULTI: "list-multi"
        case AXC_REGISTRATION_FIELD_LIST_SINGLE: "list-single"
        case AXC_REGISTRATION_FIELD_TEXT_MULTI: "text-multi"
        case AXC_REGISTRATION_FIELD_TEXT_PRIVATE: "text-private"
        case AXC_REGISTRATION_FIELD_TEXT_SINGLE: "text-single"
        default: "text-single"
        }
    }

    func rosterSubscription(_ value: axc_roster_snapshot_subscription_t) -> RosterSubscription {
        switch value {
        case AXC_ROSTER_SNAPSHOT_TO: .to
        case AXC_ROSTER_SNAPSHOT_FROM: .from
        case AXC_ROSTER_SNAPSHOT_BOTH: .both
        default: .none
        }
    }

    func presenceShow(_ value: axc_presence_snapshot_show_t) -> PresenceShow {
        switch value {
        case AXC_PRESENCE_SNAPSHOT_CHAT: .chat
        case AXC_PRESENCE_SNAPSHOT_AWAY: .away
        case AXC_PRESENCE_SNAPSHOT_XA: .extendedAway
        case AXC_PRESENCE_SNAPSHOT_DND: .doNotDisturb
        default: .available
        }
    }
}
