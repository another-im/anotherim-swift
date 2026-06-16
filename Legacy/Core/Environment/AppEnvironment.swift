import another_logger_swift
import another_xmpp_swift
import Foundation

final actor AppEnvironment {
    private(set) var accountsDB: AccountsDB?
    private(set) var clients: [String: another_xmpp_swift.ClientProto] = [:]
    private(set) var logger: another_logger_swift.LogSink

    private(set) lazy var fileManager: AnotherFileManager? = AnotherFileManager()

    private(set) lazy var thumbnailGenerator: ThumbnailGenerator = .init()
    private(set) lazy var webrtc: WebRTCWrapper = .init(logger: logger.scoped("webrtc", nil))
    private(set) lazy var callSystem: SystemCallWrapper = .init(logger: logger.scoped("callkit", nil))

    init(logger: LogSink) {
        // TODO: HIGHLY UNSECURE! Change this with proper key management
        accountsDB = try? AccountsDB(key: "12345", logger: logger.scoped("db.accounts", nil))
        self.logger = logger
    }

    func addClient(_ client: another_xmpp_swift.ClientProto) {
        clients[client.bareJid] = client
    }

    func removeClient(_ bareJidStr: String) {
        clients.removeValue(forKey: bareJidStr)
    }
}
