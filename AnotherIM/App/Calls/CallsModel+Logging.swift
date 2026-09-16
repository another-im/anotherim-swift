import another_logger_swift
import Foundation

extension CallsModel {
    func log(_ message: String, owner: BareJID? = nil, sessionID: String? = nil, callID: UUID? = nil, error: (any Error)? = nil) {
        let details = (error as? XMPPError)?.description ?? error?.localizedDescription
        log(message, owner: owner, sessionID: sessionID, callID: callID, message: details)
    }

    func log(_ event: String, owner: BareJID? = nil, sessionID: String? = nil, callID: UUID? = nil, message: String?) {
        var metadata: [String: String] = [:]
        if let owner {
            metadata["owner"] = owner.rawValue
        }
        if let sessionID {
            metadata["session"] = sessionID
        }
        if let callID {
            metadata["call"] = callID.uuidString
        }
        if let message {
            metadata["error"] = message
        }
        logger.log("[calls]", .error, event, metadata, nil)
    }
}
