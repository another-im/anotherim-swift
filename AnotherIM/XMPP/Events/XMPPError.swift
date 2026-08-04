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
        XMPPError(
            code: Int32(AXC_ERROR_INVALID_ARGUMENT.rawValue),
            category: Int32(AXC_ERROR_CATEGORY_ARGUMENT.rawValue),
            stage: Int32(AXC_PROTOCOL_STAGE_RUNTIME.rawValue),
            operationID: 0,
            actionType: 0,
            xmppCondition: 0,
            saslCondition: 0,
            tlsVerifyResult: 0,
            retryable: false,
            serverText: value,
            mechanism: nil,
            message: "Invalid bare JID"
        )
    }

    static func from(code: axc_error_t, info: OpaquePointer? = nil) -> XMPPError {
        let message = axc_error_string(code).map(String.init(cString:)) ?? "Unknown XMPP error"
        guard let info else {
            return XMPPError(
                code: Int32(code.rawValue),
                category: 0,
                stage: 0,
                operationID: 0,
                actionType: 0,
                xmppCondition: 0,
                saslCondition: 0,
                tlsVerifyResult: 0,
                retryable: false,
                serverText: nil,
                mechanism: nil,
                message: message
            )
        }

        return XMPPError(
            code: Int32(axc_error_info_code(info).rawValue),
            category: Int32(axc_error_info_category(info).rawValue),
            stage: Int32(axc_error_info_stage(info).rawValue),
            operationID: axc_error_info_operation_id(info),
            actionType: axc_error_info_action_type(info),
            xmppCondition: Int32(axc_error_info_xmpp_condition(info).rawValue),
            saslCondition: Int32(axc_error_info_sasl_condition(info).rawValue),
            tlsVerifyResult: Int32(axc_error_info_tls_verify_result(info)),
            retryable: axc_error_info_retryable(info),
            serverText: string(axc_error_info_server_text(info)),
            mechanism: string(axc_error_info_mechanism(info)),
            message: message
        )
    }
}

func checkXMPP(_ code: axc_error_t) throws {
    guard code == AXC_OK else {
        throw XMPPError.from(code: code)
    }
}

func string(_ pointer: UnsafePointer<CChar>?) -> String? {
    guard let pointer else { return nil }
    return String(cString: pointer)
}
