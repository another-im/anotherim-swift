import CryptoKit
#if canImport(Darwin)
import Darwin
#endif
import Foundation
import Security

actor AttachmentStore {
    private let rootURL: URL
    private let blobsURL: URL
    private let outboxURL: URL
    private let outboxKey: SymmetricKey

    init(applicationSupportURL: URL) throws {
        rootURL = applicationSupportURL.appendingPathComponent(
            "encrypted-attachments-v2",
            isDirectory: true
        )
        blobsURL = rootURL.appendingPathComponent("blobs", isDirectory: true)
        outboxURL = rootURL.appendingPathComponent("outbox", isDirectory: true)
        outboxKey = SymmetricKey(data: try attachmentLoadOrCreateOutboxKey())
        try attachmentRemoveLegacyStorage(applicationSupportURL: applicationSupportURL)
        try attachmentPrepareDirectory(rootURL)
        try attachmentPrepareDirectory(blobsURL)
        try attachmentPrepareDirectory(outboxURL)
    }

    func temporaryOriginalURL(account: BareJID) throws -> URL {
        let accountURL = attachmentAccountDirectoryURL(root: blobsURL, account: account)
        try attachmentPrepareDirectory(accountURL)
        return accountURL.appendingPathComponent(
            UUID().uuidString.lowercased() + ".stage",
            isDirectory: false
        )
    }

    func removeTemporary(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
    }

    func installStagedOriginal(
        _ sourceURL: URL,
        attachmentID: String,
        account: BareJID
    ) throws {
        try attachmentAtomicMove(
            from: sourceURL,
            to: try assetURL(attachmentID: attachmentID, asset: .original, account: account)
        )
    }

    func installCiphertext(
        _ data: Data,
        attachmentID: String,
        account: BareJID
    ) throws {
        let destinationURL = try assetURL(
            attachmentID: attachmentID,
            asset: .original,
            account: account
        )
        try data.write(to: destinationURL, options: .atomic)
        try attachmentProtect(destinationURL)
    }

    func installDisplayPreview(
        _ data: Data,
        attachmentID: String,
        account: BareJID
    ) throws {
        let fileID = attachmentDigest(attachmentID)
        let sealed = try AES.GCM.seal(
            data,
            using: outboxKey,
            authenticating: displayPreviewAAD(account: account, fileID: fileID)
        )
        guard let combined = sealed.combined else {
            throw CocoaError(.fileWriteUnknown)
        }
        let url = try assetURL(
            attachmentID: attachmentID,
            asset: .displayPreview,
            account: account
        )
        try combined.write(to: url, options: .atomic)
        try attachmentProtect(url)
    }

    func displayPreviewData(attachmentID: String, account: BareJID) throws -> Data {
        let fileID = attachmentDigest(attachmentID)
        let url = try assetURL(
            attachmentID: attachmentID,
            asset: .displayPreview,
            account: account
        )
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw CocoaError(.fileNoSuchFile)
        }
        let combined = try Data(contentsOf: url, options: .mappedIfSafe)
        let box = try AES.GCM.SealedBox(combined: combined)
        return try AES.GCM.open(
            box,
            using: outboxKey,
            authenticating: displayPreviewAAD(account: account, fileID: fileID)
        )
    }

    func containsDisplayPreview(attachmentID: String, account: BareJID) -> Bool {
        guard let url = try? assetURL(
            attachmentID: attachmentID,
            asset: .displayPreview,
            account: account
        ) else {
            return false
        }
        return FileManager.default.fileExists(atPath: url.path)
    }

    func originalURL(attachmentID: String, account: BareJID) throws -> URL {
        let url = try assetURL(attachmentID: attachmentID, asset: .original, account: account)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw CocoaError(.fileNoSuchFile)
        }
        return url
    }

    func previewURL(attachmentID: String, account: BareJID) throws -> URL {
        try assetURL(attachmentID: attachmentID, asset: .preview, account: account)
    }

    func existingPreviewURL(attachmentID: String, account: BareJID) throws -> URL {
        let url = try previewURL(attachmentID: attachmentID, account: account)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw CocoaError(.fileNoSuchFile)
        }
        return url
    }

    func containsOriginal(attachmentID: String, account: BareJID) -> Bool {
        guard let url = try? assetURL(
            attachmentID: attachmentID,
            asset: .original,
            account: account
        ) else {
            return false
        }
        return FileManager.default.fileExists(atPath: url.path)
    }

    func containsPreview(attachmentID: String, account: BareJID) -> Bool {
        guard let url = try? assetURL(
            attachmentID: attachmentID,
            asset: .preview,
            account: account
        ) else {
            return false
        }
        return FileManager.default.fileExists(atPath: url.path)
    }

    func removeAttachment(attachmentID: String, account: BareJID) {
        for asset in [AttachmentStoredAsset.original, .preview, .displayPreview] {
            guard let url = try? assetURL(
                attachmentID: attachmentID,
                asset: asset,
                account: account
            ) else {
                continue
            }
            try? FileManager.default.removeItem(at: url)
        }
    }

    func discard(_ draft: MessageAttachmentDraft, account: BareJID) {
        removeAttachment(attachmentID: draft.attachmentID, account: account)
    }

    func discard(_ drafts: [MessageAttachmentDraft], account: BareJID) {
        for draft in drafts {
            discard(draft, account: account)
        }
    }

    func saveTransaction(_ transaction: AttachmentSendTransaction, account: BareJID) throws {
        guard
            transaction.version == AttachmentSendTransaction.currentVersion,
            transaction.account == account.rawValue
        else {
            throw CocoaError(.fileWriteUnknown)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let plaintext = try encoder.encode(transaction)
        let sealed = try AES.GCM.seal(
            plaintext,
            using: outboxKey,
            authenticating: transactionAAD(
                account: account,
                fileID: attachmentDigest(transaction.localID)
            )
        )
        guard let combined = sealed.combined else {
            throw CocoaError(.fileWriteUnknown)
        }
        let url = try transactionURL(localID: transaction.localID, account: account)
        try combined.write(to: url, options: .atomic)
        try attachmentProtect(url)
    }

    func transaction(localID: String, account: BareJID) throws -> AttachmentSendTransaction? {
        let url = try transactionURL(localID: localID, account: account)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let transaction = try loadTransaction(url, account: account)
        guard transaction.localID == localID else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return transaction
    }

    func transactions(account: BareJID) throws -> [AttachmentSendTransaction] {
        let accountURL = attachmentAccountDirectoryURL(root: outboxURL, account: account)
        guard FileManager.default.fileExists(atPath: accountURL.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(
            at: accountURL,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        )
        .filter { $0.pathExtension == "send" }
        .map { try loadTransaction($0, account: account) }
        .sorted { lhs, rhs in
            lhs.createdAt == rhs.createdAt
                ? lhs.localID < rhs.localID
                : lhs.createdAt < rhs.createdAt
        }
    }

    func removeTransaction(localID: String, account: BareJID) {
        guard let url = try? transactionURL(localID: localID, account: account) else { return }
        try? FileManager.default.removeItem(at: url)
    }

    func pruneTemporaryFiles(account: BareJID) throws {
        let accountURL = attachmentAccountDirectoryURL(root: blobsURL, account: account)
        guard FileManager.default.fileExists(atPath: accountURL.path) else { return }
        let urls = try FileManager.default.contentsOfDirectory(
            at: accountURL,
            includingPropertiesForKeys: [.isRegularFileKey]
        )
        for url in urls where url.pathExtension == "stage" || url.pathExtension == "part" {
            try? FileManager.default.removeItem(at: url)
        }
    }

    func removeAccount(_ account: BareJID) {
        try? FileManager.default.removeItem(
            at: attachmentAccountDirectoryURL(root: blobsURL, account: account)
        )
        try? FileManager.default.removeItem(
            at: attachmentAccountDirectoryURL(root: outboxURL, account: account)
        )
    }
}

private enum AttachmentStoredAsset {
    case original
    case preview
    case displayPreview

    var suffix: String {
        switch self {
        case .original:
            ".original.blob"

        case .preview:
            ".preview.blob"

        case .displayPreview:
            ".display-preview.blob"
        }
    }
}

private extension AttachmentStore {
    func assetURL(
        attachmentID: String,
        asset: AttachmentStoredAsset,
        account: BareJID
    ) throws -> URL {
        let accountURL = attachmentAccountDirectoryURL(root: blobsURL, account: account)
        try attachmentPrepareDirectory(accountURL)
        return accountURL.appendingPathComponent(
            attachmentDigest(attachmentID) + asset.suffix,
            isDirectory: false
        )
    }

    func transactionURL(localID: String, account: BareJID) throws -> URL {
        let accountURL = attachmentAccountDirectoryURL(root: outboxURL, account: account)
        try attachmentPrepareDirectory(accountURL)
        return accountURL.appendingPathComponent(
            attachmentDigest(localID) + ".send",
            isDirectory: false
        )
    }

    func transactionAAD(account: BareJID, fileID: String) -> Data {
        Data(
            ("another.im attachment outbox v2\u{0}"
                + account.rawValue
                + "\u{0}"
                + fileID).utf8
        )
    }

    func displayPreviewAAD(account: BareJID, fileID: String) -> Data {
        Data(
            ("another.im attachment display preview v1\u{0}"
                + account.rawValue
                + "\u{0}"
                + fileID).utf8
        )
    }

    func loadTransaction(_ url: URL, account: BareJID) throws -> AttachmentSendTransaction {
        let combined = try Data(contentsOf: url, options: .mappedIfSafe)
        let box = try AES.GCM.SealedBox(combined: combined)
        let plaintext = try AES.GCM.open(
            box,
            using: outboxKey,
            authenticating: transactionAAD(
                account: account,
                fileID: url.deletingPathExtension().lastPathComponent
            )
        )
        let transaction = try JSONDecoder().decode(AttachmentSendTransaction.self, from: plaintext)
        guard
            transaction.version == AttachmentSendTransaction.currentVersion,
            transaction.account == account.rawValue
        else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return transaction
    }
}

private func attachmentAccountDirectoryURL(root: URL, account: BareJID) -> URL {
    root.appendingPathComponent(attachmentDigest(account.rawValue), isDirectory: true)
}

private func attachmentDigest(_ value: String) -> String {
    SHA256.hash(data: Data(value.utf8))
        .map { String(format: "%02x", $0) }
        .joined()
}

private func attachmentPrepareDirectory(_ url: URL) throws {
    try FileManager.default.createDirectory(
        at: url,
        withIntermediateDirectories: true,
        attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
    )
    try attachmentProtect(url)
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    var mutableURL = url
    try mutableURL.setResourceValues(values)
}

private func attachmentProtect(_ url: URL) throws {
    try FileManager.default.setAttributes(
        [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
        ofItemAtPath: url.path
    )
}

private func attachmentAtomicMove(from sourceURL: URL, to destinationURL: URL) throws {
    try attachmentPrepareDirectory(destinationURL.deletingLastPathComponent())
    guard rename(sourceURL.path, destinationURL.path) == 0 else {
        throw CocoaError(.fileWriteUnknown)
    }
}

private let attachmentOutboxKeychainService = "im.narayana.anotherim.attachments"
private let attachmentOutboxKeychainAccount = "outbox-v1"

private func attachmentLoadOrCreateOutboxKey() throws -> Data {
    if let key = try AppSharedKeychain.loadData(
        service: attachmentOutboxKeychainService,
        account: attachmentOutboxKeychainAccount
    ) {
        guard key.count == 32 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return key
    }

    let key = try Data.randomBytes(count: 32)
    try AppSharedKeychain.saveData(
        key,
        service: attachmentOutboxKeychainService,
        account: attachmentOutboxKeychainAccount,
        accessibility: attachmentOutboxKeyAccessibility
    )
    return key
}

private var attachmentOutboxKeyAccessibility: CFString {
    #if targetEnvironment(simulator)
        kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
    #else
        kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly
    #endif
}

private func attachmentRemoveLegacyStorage(applicationSupportURL: URL) throws {
    let fileManager = FileManager.default
    for name in ["attachment-staging", "encrypted-attachments"] {
        try attachmentRemoveIfPresent(
            applicationSupportURL.appendingPathComponent(name, isDirectory: true),
            fileManager: fileManager
        )
    }

    let accountsURL = applicationSupportURL.appendingPathComponent("accounts", isDirectory: true)
    guard fileManager.fileExists(atPath: accountsURL.path) else { return }
    let accountURLs = try fileManager.contentsOfDirectory(
        at: accountsURL,
        includingPropertiesForKeys: [.isDirectoryKey],
        options: [.skipsHiddenFiles]
    )
    for accountURL in accountURLs {
        let legacyURL = accountURL.appendingPathComponent(
            "xmpp.sqlite3.attachments",
            isDirectory: true
        )
        try attachmentRemoveIfPresent(legacyURL, fileManager: fileManager)
    }
}

private func attachmentRemoveIfPresent(_ url: URL, fileManager: FileManager) throws {
    do {
        try fileManager.removeItem(at: url)
    } catch let error as CocoaError where error.code == .fileNoSuchFile {
        // Already clean.
    }
}
