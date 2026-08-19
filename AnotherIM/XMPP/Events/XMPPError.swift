import AnotherXMPPC
import Foundation

struct XMPPError: Error, Equatable, CustomStringConvertible, LocalizedError {
    let code: Int32
    let category: Int32
    let stage: Int32
    let operationID: UInt64
    let actionType: UInt32
    let xmppCondition: Int32
    let saslCondition: Int32
    let tlsVerifyResult: Int32
    let retryable: Bool
    let serverText: String?
    let mechanism: String?
    let message: String

    var description: String {
        var components = ["\(message) [code=\(code), category=\(category), stage=\(stage)]"]
        if let serverText, !serverText.isEmpty {
            components.append(serverText)
        }
        return components.joined(separator: ": ")
    }

    var errorDescription: String? {
        description
    }

    static func invalidJID(_ value: String) -> XMPPError {
        from(code: AXC_STATUS_INVALID_ARGUMENT, detail: value, message: "Invalid bare JID")
    }

    static func from(
        code: axc_status_t,
        stage: axc_client_session_stage_t? = nil,
        detail: String? = nil,
        operationID: UInt64 = 0,
        actionType: UInt32 = 0,
        message explicitMessage: String? = nil
    ) -> XMPPError {
        let message = explicitMessage
            ?? axc_status_string(code).map(String.init(cString:))
            ?? "Unknown XMPP error"
        return XMPPError(
            code: Int32(code.rawValue),
            category: 0,
            stage: stage.map { Int32($0.rawValue) } ?? 0,
            operationID: operationID,
            actionType: actionType,
            xmppCondition: 0,
            saslCondition: 0,
            tlsVerifyResult: 0,
            retryable: code == AXC_STATUS_BUSY || code == AXC_STATUS_TIMEOUT || code == AXC_STATUS_IO,
            serverText: detail,
            mechanism: nil,
            message: message
        )
    }
}

func checkXMPP(_ code: axc_status_t) throws {
    guard code == AXC_STATUS_OK else {
        throw XMPPError.from(code: code)
    }
}

func string(_ pointer: UnsafePointer<CChar>?) -> String? {
    guard let pointer else { return nil }
    return String(cString: pointer)
}
