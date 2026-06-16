import another_xmpp
import Foundation

struct AccountRecord: Equatable, Identifiable {
    let bareJid: BareJID
    let password: String
    let enabled: Bool
    let selected: Bool
    let storageName: String
    let xmppDatabaseKey: Data
    let omemoDatabaseKey: Data
    let attachmentsKey: Data
    let createdAt: Date
    let updatedAt: Date

    var id: BareJID {
        bareJid
    }

    func persistentStorageMaterial(applicationSupportURL: URL) throws -> XMPPClientPersistentStorageMaterial {
        let rootDirectoryURL = applicationSupportURL
            .appendingPathComponent("data", isDirectory: true)
            .appendingPathComponent(storageName, isDirectory: true)
        let attachmentsDirectoryURL = rootDirectoryURL
            .appendingPathComponent("c", isDirectory: true)

        try FileManager.default.createDirectory(
            at: attachmentsDirectoryURL,
            withIntermediateDirectories: true
        )
        try FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: rootDirectoryURL.path
        )
        try FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: attachmentsDirectoryURL.path
        )

        return XMPPClientPersistentStorageMaterial(
            xmppDatabaseURL: rootDirectoryURL.appendingPathComponent("a"),
            xmppDatabaseKey: xmppDatabaseKey,
            omemoDatabaseURL: rootDirectoryURL.appendingPathComponent("b"),
            omemoDatabaseKey: omemoDatabaseKey,
            attachmentsDirectoryURL: attachmentsDirectoryURL,
            attachmentsKey: attachmentsKey
        )
    }
}
