import another_logger_swift
import AnotherXMPPC
import Foundation

// MARK: - Runtime structs
extension XMPPRuntime {
    struct ClientContext {
        let pointer: OpaquePointer
        let purpose: XMPPClientPurpose
        var state: XMPPConnectionState
        var initialSyncFinished: Bool
        var activeAccountSyncID: UInt64?
    }

    struct PendingOperation {
        let clientID: XMPPClientID
        let continuation: CheckedContinuation<XMPPActionResult, any Error>
    }

    struct CompletedOperation {
        let clientID: XMPPClientID
        let result: Result<XMPPActionResult, XMPPError>
    }

    struct PendingMessageSubmission {
        let clientID: XMPPClientID
        let localID: String
        let continuation: CheckedContinuation<MessageSendHandle, any Error>
    }

    struct PendingMessageDetail {
        let clientID: XMPPClientID
        let continuation: CheckedContinuation<MessageSnapshot, any Error>
    }
}

// MARK: - Runtime logger
final class XMPPLogContext: Sendable {
    let logger: LogSink

    init(logger: LogSink) {
        self.logger = logger
    }
}

func anotherIMXMPPLogCallback(_ record: UnsafePointer<axc_log_record_t>?, _ userData: UnsafeMutableRawPointer?) {
    guard let record, let userData else { return }

    let context = Unmanaged<XMPPLogContext>
        .fromOpaque(userData)
        .takeUnretainedValue()

    let value = record.pointee
    let subsystem = string(value.subsystem) ?? "axc"
    let message = string(value.message) ?? ""

    context.logger.log(
        "[xmpp]",
        .trace,
        "[\(subsystem)]",
        [
            "client": "\(value.client_id)",
            "generation": "\(value.connection_generation)",
            "sequence": "\(value.sequence)",
            "message": message
        ],
        nil
    )
}

// MARK: - Strings
final class TemporaryCString {
    let pointer: UnsafeMutablePointer<CChar>

    init(_ value: String) throws {
        guard let pointer = strdup(value) else {
            throw XMPPError.from(code: AXC_ERROR_OUT_OF_MEMORY)
        }
        self.pointer = pointer
    }

    var constPointer: UnsafePointer<CChar> {
        UnsafePointer(pointer)
    }

    deinit {
        free(pointer)
    }
}
