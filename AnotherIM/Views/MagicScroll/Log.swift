import os.log

enum Log {
    static let generic = Logger(OSLog.makeOSLogInDebug { OSLog(subsystem: "MessagingUI", category: "generic") })
    static let layout = Logger(OSLog.makeOSLogInDebug { OSLog(subsystem: "MessagingUI", category: "layout") })
}

private extension OSLog {
    @inline(__always)
    static func makeOSLogInDebug(isEnabled _: Bool = true, _ factory: () -> OSLog) -> OSLog {
        #if DEBUG
            return factory()
        #else
            return .disabled
        #endif
    }
}
