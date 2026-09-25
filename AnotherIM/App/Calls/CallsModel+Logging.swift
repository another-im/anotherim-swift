import Foundation

extension CallsModel {
    func log(_ message: String, account: BareJID? = nil, sid: String? = nil, error: (any Error)? = nil) {
        let details = (error as? XMPPError)?.description ?? error?.localizedDescription
        log(message, account: account, sid: sid, message: details)
    }

    func log(_ event: String, account: BareJID? = nil, sid: String? = nil, message: String?) {
        var metadata: [String: String] = [:]
        if let account {
            metadata["account"] = account.rawValue
        }
        if let sid {
            metadata["sid"] = sid
        }
        if let message {
            metadata["error"] = message
        }
        logger.log("[calls]", .error, event, metadata, nil)
    }
}
