import AnotherXMPPC
import Foundation

extension XMPPRuntime {
    @discardableResult
    func startCall(to peer: BareJID, media: XMPPCallMedia, account: BareJID) throws -> XMPPOperationID {
        let peerCString = try TemporaryCString(peer.rawValue)
        return try send(requiredOnlineAccountClientID(account)) { action, operationID in
            axc_action_make_call_start(action, operationID, peerCString.constPointer, media.rawValue)
        }
    }

    @discardableResult
    func respondToCall(_ response: axc_call_response_t, sessionID: String, account: BareJID) throws -> XMPPOperationID {
        let sessionCString = try TemporaryCString(sessionID)
        return try send(requiredOnlineAccountClientID(account)) { action, operationID in
            axc_action_make_call_respond(action, operationID, sessionCString.constPointer, response)
        }
    }

    @discardableResult
    func setCallLocalDescription(
        _ sdp: String,
        type: XMPPCallDescriptionType,
        sessionID: String,
        account: BareJID
    ) throws -> XMPPOperationID {
        guard type != .unknown else {
            throw XMPPError.from(code: AXC_ERROR_INVALID_ARGUMENT)
        }
        let sessionCString = try TemporaryCString(sessionID)
        let sdpCString = try TemporaryCString(sdp)
        return try send(requiredOnlineAccountClientID(account)) { action, operationID in
            axc_action_make_call_set_local_description(
                action,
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
        return try send(requiredOnlineAccountClientID(account)) { action, operationID in
            axc_action_make_call_add_ice_candidate(
                action,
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
        return try send(requiredOnlineAccountClientID(account)) { action, operationID in
            axc_action_make_call_end(action, operationID, sessionCString.constPointer, reason.cValue)
        }
    }

    @discardableResult
    func reportCallMediaState(
        _ state: XMPPCallMediaState,
        sessionID: String,
        account: BareJID
    ) throws -> XMPPOperationID {
        guard state != .unknown else {
            throw XMPPError.from(code: AXC_ERROR_INVALID_ARGUMENT)
        }
        let sessionCString = try TemporaryCString(sessionID)
        return try send(requiredOnlineAccountClientID(account)) { action, operationID in
            axc_action_make_call_report_media_state(
                action,
                operationID,
                sessionCString.constPointer,
                state.cValue
            )
        }
    }
}
