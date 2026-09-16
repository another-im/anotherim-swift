import AnotherXMPPC
import Foundation

extension XMPPRuntime {
    @discardableResult
    func startCall(to peer: BareJID, media: XMPPCallMedia, account: BareJID) throws -> XMPPOperationID? {
        guard
            let clientID = accountClients[account],
            clients[clientID]?.state.permitsOnlineActions == true
        else { return nil }
        let peerCString = try TemporaryCString(peer.rawValue)
        return try perform(clientID) { client, operationID in
            axc_client_call_start(client, operationID, peerCString.constPointer, media.rawValue)
        }
    }

    @discardableResult
    func respondToCall(_ response: axc_call_response_t, sessionID: String, account: BareJID) throws -> XMPPOperationID {
        let sessionCString = try TemporaryCString(sessionID)
        let clientID: XMPPClientID
        if Self.callResponseRequiresOnlineClient(response) {
            clientID = try requiredOnlineAccountClientID(account)
        } else {
            clientID = try requiredClientID(for: account)
        }
        return try perform(clientID) { client, operationID in
            axc_client_call_respond(client, operationID, sessionCString.constPointer, response)
        }
    }

    nonisolated static func callResponseRequiresOnlineClient(_ response: axc_call_response_t) -> Bool {
        response != AXC_CALL_RESPONSE_REJECT
    }

    @discardableResult
    func setCallLocalDescription(
        _ sdp: String,
        type: XMPPCallDescriptionType,
        sessionID: String,
        account: BareJID
    ) throws -> XMPPOperationID {
        guard type != .unknown else {
            throw XMPPError.from(code: AXC_STATUS_INVALID_ARGUMENT)
        }
        let sessionCString = try TemporaryCString(sessionID)
        let sdpCString = try TemporaryCString(sdp)
        return try perform(requiredOnlineAccountClientID(account)) { client, operationID in
            axc_client_call_set_local_description(
                client,
                operationID,
                sessionCString.constPointer,
                type.cValue,
                sdpCString.constPointer
            )
        }
    }

    @discardableResult
    func addCallICECandidate(
        _ candidate: String,
        mid: String?,
        mLineIndex: Int32,
        sessionID: String,
        account: BareJID
    ) throws -> XMPPOperationID {
        let sessionCString = try TemporaryCString(sessionID)
        let candidateCString = try TemporaryCString(candidate)
        let midCString = try mid.map(TemporaryCString.init)
        return try perform(requiredOnlineAccountClientID(account)) { client, operationID in
            axc_client_call_add_ice_candidate(
                client,
                operationID,
                sessionCString.constPointer,
                candidateCString.constPointer,
                midCString?.constPointer,
                mLineIndex
            )
        }
    }

    @discardableResult
    func endCall(sessionID: String, reason: XMPPCallReason, account: BareJID) throws -> XMPPOperationID {
        let sessionCString = try TemporaryCString(sessionID)
        return try perform(requiredClientID(for: account)) { client, operationID in
            axc_client_call_end(client, operationID, sessionCString.constPointer, reason.cValue)
        }
    }

    @discardableResult
    func reportCallMediaState(
        _ state: XMPPCallMediaState,
        sessionID: String,
        account: BareJID
    ) throws -> XMPPOperationID {
        guard state != .unknown else {
            throw XMPPError.from(code: AXC_STATUS_INVALID_ARGUMENT)
        }
        let sessionCString = try TemporaryCString(sessionID)
        return try perform(requiredClientID(for: account)) { client, operationID in
            axc_client_call_report_media_state(client, operationID, sessionCString.constPointer, state.cValue)
        }
    }

    func callHistoryPage(
        pageSize: Int,
        before: XMPPCallHistoryCursor? = nil,
        account: BareJID
    ) throws -> XMPPCallHistoryPage {
        guard pageSize > 0 else {
            throw XMPPError.from(code: AXC_STATUS_INVALID_ARGUMENT)
        }

        let client = try requiredClientPointer(for: requiredClientID(for: account))
        var pagePointer: UnsafeMutablePointer<axc_call_history_page_t>?
        let result: axc_status_t
        if let before {
            result = before.sessionID.withCString { sessionPointer in
                var cursor = axc_call_history_cursor_t()
                cursor.started_at = before.startedAt
                cursor.session_id = sessionPointer
                return axc_client_call_history_page(client, pageSize, &cursor, &pagePointer)
            }
        } else {
            result = axc_client_call_history_page(client, pageSize, nil, &pagePointer)
        }
        try checkXMPP(result)

        guard let page = pagePointer else {
            throw XMPPError.from(code: AXC_STATUS_INTERNAL)
        }
        defer {
            var pointer: UnsafeMutablePointer<axc_call_history_page_t>? = page
            axc_call_history_page_free(&pointer)
        }

        var items: [XMPPCallHistoryItem] = []
        if !XMPPRuntime.pageIsEmpty(page: page.pointee) {
            guard let itemPointer = page.pointee.items else {
                throw XMPPError.from(code: AXC_STATUS_CORRUPT)
            }
            items.reserveCapacity(page.pointee.count)
            for index in 0 ..< page.pointee.count {
                let item = itemPointer[index]
                guard
                    let sessionID = string(item.session_id),
                    let peerValue = string(item.peer_jid),
                    let peerJID = try? BareJID(peerValue)
                else {
                    throw XMPPError.from(code: AXC_STATUS_CORRUPT)
                }
                items.append(XMPPCallHistoryItem(
                    sessionID: sessionID,
                    peerJID: peerJID,
                    direction: XMPPCallHistoryDirection(item.direction),
                    media: XMPPCallMedia(rawValue: item.media_mask),
                    startedAt: item.started_at,
                    connectedAt: item.has_connected_at ? item.connected_at : nil,
                    endedAt: item.ended_at,
                    outcome: XMPPCallHistoryOutcome(item.outcome),
                    seen: item.seen
                ))
            }
        }

        var beforeCursor: XMPPCallHistoryCursor?
        if page.pointee.has_more {
            guard let sessionID = string(page.pointee.before.session_id) else {
                throw XMPPError.from(code: AXC_STATUS_CORRUPT)
            }
            beforeCursor = XMPPCallHistoryCursor(
                startedAt: page.pointee.before.started_at,
                sessionID: sessionID
            )
        }

        return XMPPCallHistoryPage(
            items: items,
            hasMore: page.pointee.has_more,
            before: beforeCursor,
            unseenMissedCount: UInt64(page.pointee.unseen_missed_count)
        )
    }

    func markCallHistorySeen(sessionID: String, account: BareJID) throws {
        let client = try requiredClientPointer(for: requiredClientID(for: account))
        try checkXMPP(sessionID.withCString { sessionPointer in
            axc_client_call_history_mark_seen(client, sessionPointer)
        })
    }

    func hideCallHistory(sessionID: String, account: BareJID) throws {
        let client = try requiredClientPointer(for: requiredClientID(for: account))
        try checkXMPP(sessionID.withCString { sessionPointer in
            axc_client_call_history_hide(client, sessionPointer)
        })
    }
}

private extension XMPPRuntime {
    static func pageIsEmpty(page: axc_call_history_page_t) -> Bool {
        let cnt = page.count
        return cnt == 0
    }
}
