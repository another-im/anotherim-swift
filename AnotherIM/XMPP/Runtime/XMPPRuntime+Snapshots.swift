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
        var pointer: UnsafeMutablePointer<axc_blocking_snapshot_t>?
        try checkXMPP(axc_client_blocking_snapshot(client, &pointer))
        guard let snapshot = pointer else {
            throw XMPPError.from(code: AXC_STATUS_INTERNAL)
        }
        defer {
            var pointer: UnsafeMutablePointer<axc_blocking_snapshot_t>? = snapshot
            axc_blocking_snapshot_free(&pointer)
        }

        let support: BlockingSupport = switch snapshot.pointee.support {
        case AXC_BLOCKING_SNAPSHOT_UNSUPPORTED: .unsupported
        case AXC_BLOCKING_SNAPSHOT_SUPPORTED: .supported
        default: .unknown
        }
        let values = (0 ..< snapshot.pointee.count)
            .compactMap { index in
                snapshot.pointee.items.flatMap { string($0[index]) }
            }
            .sorted()
        return BlockingSnapshot(
            support: support,
            ready: snapshot.pointee.ready,
            pending: snapshot.pointee.pending,
            error: snapshot.pointee.status == AXC_STATUS_OK
                ? nil
                : XMPPError.from(code: snapshot.pointee.status),
            jids: values
        )
    }

    func serverCapabilitiesSnapshot(clientID: XMPPClientID) throws -> ServerCapabilitiesSnapshot {
        let client = try requiredClientPointer(for: clientID)
        var pointer: UnsafeMutablePointer<axc_server_capabilities_snapshot_t>?
        try checkXMPP(axc_client_server_capabilities_snapshot(client, &pointer))
        guard let snapshot = pointer else {
            throw XMPPError.from(code: AXC_STATUS_INTERNAL)
        }
        defer {
            var pointer: UnsafeMutablePointer<axc_server_capabilities_snapshot_t>? = snapshot
            axc_server_capabilities_snapshot_free(&pointer)
        }

        var identities: [ServerIdentitySnapshot] = []
        if let pointer = snapshot.pointee.identities {
            identities.reserveCapacity(snapshot.pointee.identity_count)
            for index in 0 ..< snapshot.pointee.identity_count {
                let identity = pointer[index]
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
        }
        let values = (0 ..< snapshot.pointee.feature_count)
            .compactMap { index in
                snapshot.pointee.features.flatMap { string($0[index]) }
            }
            .sorted()
        return ServerCapabilitiesSnapshot(
            ready: snapshot.pointee.ready,
            pending: snapshot.pointee.pending,
            error: snapshot.pointee.status == AXC_STATUS_OK
                ? nil
                : XMPPError.from(code: snapshot.pointee.status),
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
        var pointer: UnsafeMutablePointer<axc_chat_snapshot_t>?
        try checkXMPP(axc_client_chat_snapshot(client, &pointer))
        guard let snapshot = pointer else {
            throw XMPPError.from(code: AXC_STATUS_INTERNAL)
        }
        defer {
            var pointer: UnsafeMutablePointer<axc_chat_snapshot_t>? = snapshot
            axc_chat_snapshot_free(&pointer)
        }

        var items: [ChatSummarySnapshot] = []
        if let pointer = snapshot.pointee.items {
            items.reserveCapacity(snapshot.pointee.count)
            for index in 0 ..< snapshot.pointee.count {
                let item = pointer[index]
                guard
                    let peerValue = string(item.peer_jid),
                    let peerJID = try? BareJID(peerValue)
                else {
                    continue
                }
                items.append(ChatSummarySnapshot(
                    peerJID: peerJID,
                    lastLocalID: string(item.last_local_id) ?? "",
                    preview: string(item.preview),
                    previewTruncated: item.preview_truncated,
                    retracted: item.retracted,
                    timestamp: item.timestamp,
                    archiveSequence: item.archive_sequence,
                    direction: MessageDirection(item.direction),
                    delivery: MessageDeliveryState(item.delivery),
                    displayed: item.displayed,
                    encryption: MessageEncryptionState(item.encryption),
                    unreadCount: UInt64(item.unread_count)
                ))
            }
        }
        return ChatSnapshot(revision: 0, items: items)
    }

    func rosterSnapshot(clientID: XMPPClientID) throws -> RosterSnapshot {
        let client = try requiredClientPointer(for: clientID)
        var pointer: UnsafeMutablePointer<axc_roster_snapshot_t>?
        try checkXMPP(axc_client_roster_snapshot(client, &pointer))
        guard let snapshot = pointer else {
            throw XMPPError.from(code: AXC_STATUS_INTERNAL)
        }
        defer {
            var pointer: UnsafeMutablePointer<axc_roster_snapshot_t>? = snapshot
            axc_roster_snapshot_free(&pointer)
        }

        var items: [RosterContactSnapshot] = []
        if let pointer = snapshot.pointee.items {
            items.reserveCapacity(snapshot.pointee.count)
            for index in 0 ..< snapshot.pointee.count {
                let item = pointer[index]
                guard
                    let jidValue = string(item.jid),
                    let jid = try? BareJID(jidValue)
                else {
                    continue
                }
                let groups = item.groups.map { pointer in
                    (0 ..< item.group_count).compactMap { string(pointer[$0]) }
                } ?? []
                items.append(RosterContactSnapshot(
                    jid: jid,
                    name: string(item.name),
                    subscription: rosterSubscription(item.subscription),
                    ask: item.pending_out ? .subscribe : .none,
                    approved: item.approved,
                    groups: groups
                ))
            }
        }
        return RosterSnapshot(
            revision: 0,
            version: string(snapshot.pointee.version),
            items: items.sorted()
        )
    }

    func presenceSnapshot(clientID: XMPPClientID) throws -> PresenceRosterSnapshot {
        let client = try requiredClientPointer(for: clientID)
        var pointer: UnsafeMutablePointer<axc_presence_snapshot_t>?
        try checkXMPP(axc_client_presence_snapshot(client, &pointer))
        guard let snapshot = pointer else {
            throw XMPPError.from(code: AXC_STATUS_INTERNAL)
        }
        defer {
            var pointer: UnsafeMutablePointer<axc_presence_snapshot_t>? = snapshot
            axc_presence_snapshot_free(&pointer)
        }

        var contacts: [PresenceContactSnapshot] = []
        if let pointer = snapshot.pointee.contacts {
            contacts.reserveCapacity(snapshot.pointee.count)
            for index in 0 ..< snapshot.pointee.count {
                let contact = pointer[index]
                guard
                    let jidValue = string(contact.jid),
                    let jid = try? BareJID(jidValue)
                else {
                    continue
                }
                var resources: [PresenceResourceSnapshot] = []
                if let resourcePointer = contact.resources {
                    resources.reserveCapacity(contact.resource_count)
                    for resourceIndex in 0 ..< contact.resource_count {
                        let resource = resourcePointer[resourceIndex]
                        resources.append(PresenceResourceSnapshot(
                            fullJID: string(resource.full_jid) ?? "",
                            resource: string(resource.resource) ?? "",
                            show: presenceShow(resource.show),
                            status: string(resource.status),
                            priority: Int(resource.priority),
                            capabilitiesNode: nil,
                            capabilitiesVersion: nil,
                            capabilitiesHash: nil,
                            updatedAt: Date()
                        ))
                    }
                }
                contacts.append(PresenceContactSnapshot(
                    jid: jid,
                    selectedFullJID: string(contact.selected_full_jid),
                    show: presenceShow(contact.show),
                    status: string(contact.status),
                    priority: Int(contact.priority),
                    resources: resources,
                    pendingInboundSubscription: contact.pending_inbound_subscription,
                    pendingOutboundSubscription: contact.pending_outbound_subscription,
                    updatedAt: Date()
                ))
            }
        }
        return PresenceRosterSnapshot(revision: 0, contacts: contacts)
    }

    func nickSnapshot(jid: BareJID, clientID: XMPPClientID) throws -> NickSnapshot? {
        let client = try requiredClientPointer(for: clientID)
        var pointer: UnsafeMutablePointer<axc_nick_snapshot_t>?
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
            var pointer: UnsafeMutablePointer<axc_nick_snapshot_t>? = snapshot
            axc_nick_snapshot_free(&pointer)
        }
        return NickSnapshot(
            jid: jid,
            value: string(snapshot.pointee.nickname)
        )
    }

    func avatarSnapshot(jid: BareJID, clientID: XMPPClientID) throws -> AvatarSnapshot? {
        let client = try requiredClientPointer(for: clientID)
        var pointer: UnsafeMutablePointer<axc_avatar_snapshot_t>?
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
            var pointer: UnsafeMutablePointer<axc_avatar_snapshot_t>? = snapshot
            axc_avatar_snapshot_free(&pointer)
        }
        let length = snapshot.pointee.data_length
        let data = snapshot.pointee.data.map { Data(bytes: $0, count: length) } ?? Data()
        return AvatarSnapshot(
            jid: jid,
            hash: string(snapshot.pointee.identifier),
            mimeType: string(snapshot.pointee.mime),
            source: .unknown,
            byteCount: length,
            width: UInt32(snapshot.pointee.width),
            height: UInt32(snapshot.pointee.height),
            data: data
        )
    }

    func vCardSnapshot(jid: BareJID, clientID: XMPPClientID) throws -> VCardSnapshot? {
        let client = try requiredClientPointer(for: clientID)
        var pointer: UnsafeMutablePointer<axc_vcard_snapshot_t>?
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
            var pointer: UnsafeMutablePointer<axc_vcard_snapshot_t>? = snapshot
            axc_vcard_snapshot_free(&pointer)
        }
        return VCardSnapshot(
            jid: jid,
            fullName: string(snapshot.pointee.full_name),
            nickname: string(snapshot.pointee.nickname)
        )
    }

    func bookmarkSnapshots(clientID: XMPPClientID) throws -> [BookmarkSnapshot] {
        let client = try requiredClientPointer(for: clientID)
        var pointer: UnsafeMutablePointer<axc_bookmarks_snapshot_t>?
        try checkXMPP(axc_client_bookmarks_snapshot(client, &pointer))
        guard let snapshot = pointer else {
            throw XMPPError.from(code: AXC_STATUS_INTERNAL)
        }
        defer {
            var pointer: UnsafeMutablePointer<axc_bookmarks_snapshot_t>? = snapshot
            axc_bookmarks_snapshot_free(&pointer)
        }

        var items: [BookmarkSnapshot] = []
        if let pointer = snapshot.pointee.items {
            items.reserveCapacity(snapshot.pointee.count)
            for index in 0 ..< snapshot.pointee.count {
                let item = pointer[index]
                guard
                    let roomValue = string(item.room_jid),
                    let roomJID = try? BareJID(roomValue)
                else {
                    continue
                }
                items.append(BookmarkSnapshot(
                    roomJID: roomJID,
                    name: string(item.name),
                    autojoin: item.autojoin,
                    nick: string(item.nick),
                    password: string(item.password),
                    extensionsXML: string(item.extensions_xml)
                ))
            }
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
        guard let viewPointer = axc_omemo_snapshot_view(snapshot) else {
            throw XMPPError.from(code: AXC_STATUS_CORRUPT)
        }

        let view = viewPointer.pointee
        let policy = OMEMOPolicy(view.policy)
        var trustedCount = 0
        var unknownCount = 0
        var distrustedCount = 0
        var missingBundleCount = 0
        var listedLegacy = 0
        var listedV2 = 0
        for index in 0 ..< view.device_count {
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

        let devicesKnown = view.v2.devices_known || view.legacy.devices_known
        let effectiveProfile: axc_omemo_public_profile_t = if listedV2 > 0 {
            AXC_OMEMO_PUBLIC_PROFILE_V2
        } else if listedLegacy > 0 {
            AXC_OMEMO_PUBLIC_PROFILE_LEGACY
        } else {
            AXC_OMEMO_PUBLIC_PROFILE_NONE
        }
        let effectiveProtocol = OMEMOProtocol(effectiveProfile)
        let profile: axc_omemo_profile_snapshot_t? = switch effectiveProfile {
        case AXC_OMEMO_PUBLIC_PROFILE_V2: view.v2
        case AXC_OMEMO_PUBLIC_PROFILE_LEGACY: view.legacy
        default: nil
        }
        let effectiveState = profile?.effective_state ?? AXC_OMEMO_EFFECTIVE_NONE
        let blockingOwnDeviceCount = Int(profile?.blocking_own_device_count ?? 0)
        let blockingPeerDeviceCount = Int(profile?.blocking_peer_device_count ?? 0)
        let trustBlockingOwnDeviceCount = Int(profile?.trust_blocking_own_device_count ?? 0)
        let trustBlockingPeerDeviceCount = Int(profile?.trust_blocking_peer_device_count ?? 0)
        let pendingOwnDeviceCount = Int(profile?.pending_own_device_count ?? 0)
        let pendingPeerDeviceCount = Int(profile?.pending_peer_device_count ?? 0)
        let readinessActive = profile?.readiness_active ?? false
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
            policyReason: string(view.policy_reason)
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
        guard let view = axc_omemo_snapshot_view(snapshot) else {
            throw XMPPError.from(code: AXC_STATUS_CORRUPT)
        }

        var identities: [OMEMOIdentitySnapshot] = []
        for index in 0 ..< view.pointee.device_count {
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
        guard let viewPointer = axc_registration_snapshot_view(snapshot) else {
            throw XMPPError.from(code: AXC_STATUS_CORRUPT)
        }
        let view = viewPointer.pointee

        switch view.state {
        case AXC_REGISTRATION_FLOWS:
            return .registrationFlows(registrationFlows(snapshot, count: view.flow_count))
        case AXC_REGISTRATION_CHALLENGE:
            return .registrationChallenge(registrationChallenge(snapshot, view: view))
        case AXC_REGISTRATION_SUCCEEDED:
            return .registrationSucceeded(RegistrationSuccess(
                jid: string(view.success_jid),
                username: string(view.success_username)
            ))
        case AXC_REGISTRATION_FAILED:
            let detail = [string(view.failure_condition), string(view.failure_text)]
                .compactMap { $0 }
                .filter { !$0.isEmpty }
                .joined(separator: ": ")
            return .registrationFailed(XMPPError.from(
                code: view.failure_status == AXC_STATUS_OK
                    ? AXC_STATUS_CONSTRAINT
                    : view.failure_status,
                detail: detail.isEmpty ? nil : detail
            ))
        case AXC_REGISTRATION_CANCELLED:
            return nil
        default:
            return nil
        }
    }

    func registrationFlows(_ snapshot: OpaquePointer, count: Int) -> [RegistrationFlow] {
        var flows: [RegistrationFlow] = []
        for flowIndex in 0 ..< count {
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

    func registrationChallenge(
        _ snapshot: OpaquePointer,
        view: axc_registration_snapshot_view_t
    ) -> RegistrationChallenge {
        let kind: RegistrationChallenge.Kind
        if view.challenge_kind == AXC_REGISTRATION_CHALLENGE_OOB {
            kind = .outOfBand
        } else if view.challenge_kind == AXC_REGISTRATION_CHALLENGE_DATA_FORM
            || view.challenge_kind == AXC_REGISTRATION_CHALLENGE_LEGACY_FIELDS
        {
            kind = .form
        } else {
            kind = .unknown
        }

        let instructions = view.instructions.map { pointer in
            (0 ..< view.instruction_count)
                .compactMap { string(pointer[$0]) }
                .joined(separator: "\n")
        } ?? ""
        var fields: [RegistrationField] = []
        for index in 0 ..< view.field_count {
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
            title: string(view.title),
            instructions: instructions.isEmpty ? nil : instructions,
            outOfBandURL: string(view.oob_url).flatMap(URL.init(string:)),
            outOfBandDescription: string(view.oob_description),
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
