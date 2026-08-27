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
        return try perform(try requiredOnlineAccountClientID(account)) { client, operationID in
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
        return try perform(try requiredOnlineAccountClientID(account)) { client, operationID in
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
        return try perform(try requiredClientID(for: account)) { client, operationID in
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
        return try perform(try requiredClientID(for: account)) { client, operationID in
            axc_client_call_report_media_state(client, operationID, sessionCString.constPointer, state.cValue)
        }
    }
}
