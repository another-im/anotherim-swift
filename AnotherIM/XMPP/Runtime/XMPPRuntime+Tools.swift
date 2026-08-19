import another_logger_swift
import AnotherXMPPC
import Foundation

extension XMPPRuntime {
    struct ClientContext {
        let pointer: OpaquePointer
        let purpose: XMPPClientPurpose
        var state: XMPPConnectionState
        var initialSyncFinished: Bool
    }

    struct PendingOperation {
        let clientID: XMPPClientID
        let continuation: CheckedContinuation<XMPPActionResult, any Error>
    }

    struct CompletedOperation {
        let clientID: XMPPClientID
        let result: Result<XMPPActionResult, XMPPError>
    }
}

final class XMPPLogContext: Sendable {
    let logger: LogSink

    init(logger: LogSink) {
        self.logger = logger
    }
}

func anotherIMXMPPLogCallback(
    _ userData: UnsafeMutableRawPointer?,
    _ subsystemPointer: UnsafePointer<CChar>?,
    _ eventPointer: UnsafePointer<CChar>?,
    _ detailPointer: UnsafePointer<CChar>?
) {
    guard let userData else { return }

    let context = Unmanaged<XMPPLogContext>
        .fromOpaque(userData)
        .takeUnretainedValue()
    let subsystem = string(subsystemPointer) ?? "axc"
    let event = string(eventPointer) ?? "event"
    let detail = string(detailPointer) ?? ""

    context.logger.log(
        "[xmpp]",
        .trace,
        "[\(subsystem)] \(event)",
        ["detail": detail],
        nil
    )
}

final class TemporaryCString {
    let pointer: UnsafeMutablePointer<CChar>

    init(_ value: String) throws {
        guard let pointer = strdup(value) else {
            throw XMPPError.from(code: AXC_STATUS_OUT_OF_MEMORY)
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
