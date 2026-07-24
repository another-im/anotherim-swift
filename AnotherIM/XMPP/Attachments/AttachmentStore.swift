import AnotherXMPPC
import CryptoKit
#if canImport(Darwin)
import Darwin
#endif
import Foundation

actor AttachmentStore {
    private let rootURL: URL
    private let draftsURL: URL
    private let messagesURL: URL

    init(applicationSupportURL: URL) throws {
        rootURL = applicationSupportURL.appendingPathComponent(
            "encrypted-attachments",
            isDirectory: true
        )
        draftsURL = rootURL.appendingPathComponent("drafts", isDirectory: true)
        messagesURL = rootURL.appendingPathComponent("messages", isDirectory: true)
        try attachmentRemoveLegacyStorage(applicationSupportURL: applicationSupportURL)
        do {
            try FileManager.default.removeItem(at: draftsURL)
        } catch let error as CocoaError where error.code == .fileNoSuchFile {
            // No stale drafts to remove.
        }
        try attachmentPrepareDirectory(rootURL)
        try attachmentPrepareDirectory(draftsURL)
        try attachmentPrepareDirectory(messagesURL)
    }

    func stage(
        source: AttachmentPlainSource,
        draftID: UUID,
        account: BareJID
    ) async throws -> AttachmentCryptoMaterial {
        let destinationURL = try ciphertextURL(for: .draft(draftID), account: account)
        return try await attachmentDetachedValue(priority: .userInitiated) {
            try AttachmentCryptoBridge.encrypt(
                source: source,
                destinationURL: destinationURL
            )
        }
    }

    func promote(
        _ drafts: [MessageAttachmentDraft],
        localID: String,
        account: BareJID
    ) throws -> [MessageAttachmentDraft] {
        var promoted: [(source: URL, destination: URL)] = []
        var result = drafts
        do {
            for index in result.indices {
                let attachmentID = localID + ":" + String(index)
                let sourceURL = try ciphertextURL(for: result[index].storage, account: account)
                let destinationURL = try ciphertextURL(for: .message(attachmentID), account: account)
                guard FileManager.default.fileExists(atPath: sourceURL.path) else {
                    throw CocoaError(.fileNoSuchFile)
                }
                if sourceURL != destinationURL {
                    try attachmentAtomicMove(from: sourceURL, to: destinationURL)
                    promoted.append((sourceURL, destinationURL))
                }
                result[index].storage = .message(attachmentID)
            }
            return result
        } catch {
            for move in promoted.reversed() {
                try? attachmentAtomicMove(from: move.destination, to: move.source)
            }
            throw error
        }
    }

    func installCiphertext(
        _ data: Data,
        metadata: AttachmentLocalMetadata,
        attachment: AttachmentSnapshot,
        account: BareJID
    ) throws {
        let destinationURL = try ciphertextURL(
            for: .message(attachment.attachmentID),
            account: account
        )
        do {
            try data.write(to: destinationURL, options: .atomic)
            try attachmentProtect(destinationURL)
            try saveMetadata(metadata, attachment: attachment, account: account)
        } catch {
            removeAttachment(attachmentID: attachment.attachmentID, account: account)
            throw error
        }
    }

    func saveMetadata(
        _ metadata: AttachmentLocalMetadata,
        attachment: AttachmentSnapshot,
        account: BareJID
    ) throws {
        let plaintext = try JSONEncoder().encode(metadata)
        let key = try metadataKey(for: attachment)
        let sealed = try AES.GCM.seal(
            plaintext,
            using: key,
            authenticating: metadataAAD(for: attachment, account: account)
        )
        guard let combined = sealed.combined else {
            throw CocoaError(.fileWriteUnknown)
        }
        let url = try metadataURL(attachmentID: attachment.attachmentID, account: account)
        try combined.write(to: url, options: .atomic)
        try attachmentProtect(url)
    }

    func metadata(
        for attachment: AttachmentSnapshot,
        account: BareJID
    ) throws -> AttachmentLocalMetadata? {
        guard contains(attachmentID: attachment.attachmentID, account: account) else {
            removeMetadata(attachmentID: attachment.attachmentID, account: account)
            return nil
        }
        let url = try metadataURL(attachmentID: attachment.attachmentID, account: account)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let combined = try Data(contentsOf: url, options: .mappedIfSafe)
        let box = try AES.GCM.SealedBox(combined: combined)
        let plaintext = try AES.GCM.open(
            box,
            using: metadataKey(for: attachment),
            authenticating: metadataAAD(for: attachment, account: account)
        )
        return try JSONDecoder().decode(AttachmentLocalMetadata.self, from: plaintext)
    }

    func ciphertextURL(
        for attachmentID: String,
        account: BareJID
    ) throws -> URL {
        let url = try ciphertextURL(for: .message(attachmentID), account: account)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw CocoaError(.fileNoSuchFile)
        }
        return url
    }

    func ciphertextURL(
        for draft: MessageAttachmentDraft,
        account: BareJID
    ) throws -> URL {
        let url = try ciphertextURL(for: draft.storage, account: account)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw CocoaError(.fileNoSuchFile)
        }
        return url
    }

    func contains(attachmentID: String, account: BareJID) -> Bool {
        guard let url = try? ciphertextURL(for: .message(attachmentID), account: account) else {
            return false
        }
        return FileManager.default.fileExists(atPath: url.path)
    }

    func removeAttachment(attachmentID: String, account: BareJID) {
        if let url = try? ciphertextURL(for: .message(attachmentID), account: account) {
            try? FileManager.default.removeItem(at: url)
        }
        removeMetadata(attachmentID: attachmentID, account: account)
    }

    func discard(_ draft: MessageAttachmentDraft, account: BareJID) {
        guard let url = try? ciphertextURL(for: draft.storage, account: account) else { return }
        try? FileManager.default.removeItem(at: url)
    }

    func discard(_ drafts: [MessageAttachmentDraft], account: BareJID) {
        for draft in drafts {
            discard(draft, account: account)
        }
    }

    func clearDrafts() throws {
        try attachmentRemoveIfPresent(draftsURL, fileManager: .default)
        try attachmentPrepareDirectory(draftsURL)
    }

    func removeAccount(_ account: BareJID) {
        try? FileManager.default.removeItem(at: attachmentAccountDirectoryURL(root: draftsURL, account: account))
        try? FileManager.default.removeItem(at: attachmentAccountDirectoryURL(root: messagesURL, account: account))
    }
}

private extension AttachmentStore {
    func metadataKey(for attachment: AttachmentSnapshot) throws -> SymmetricKey {
        guard let key = attachment.key, key.count == Int(AXC_ATTACHMENT_KEY_SIZE) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: key),
            salt: Data("another.im attachment metadata v1".utf8),
            info: Data(attachment.attachmentID.utf8),
            outputByteCount: 32
        )
    }

    func metadataAAD(for attachment: AttachmentSnapshot, account: BareJID) -> Data {
        Data((account.rawValue + "\u{0}" + attachment.attachmentID).utf8)
    }

    func metadataURL(attachmentID: String, account: BareJID) throws -> URL {
        let accountURL = attachmentAccountDirectoryURL(root: messagesURL, account: account)
        try attachmentPrepareDirectory(accountURL)
        return accountURL.appendingPathComponent(
            attachmentDigest(attachmentID) + ".meta",
            isDirectory: false
        )
    }

    func removeMetadata(attachmentID: String, account: BareJID) {
        guard let url = try? metadataURL(attachmentID: attachmentID, account: account) else { return }
        try? FileManager.default.removeItem(at: url)
    }

    func ciphertextURL(for key: AttachmentStorageKey, account: BareJID) throws -> URL {
        let root: URL
        let identifier: String
        switch key {
        case .draft(let id):
            root = draftsURL
            identifier = id.uuidString.lowercased()

        case .message(let id):
            root = messagesURL
            identifier = id
        }
        let accountURL = attachmentAccountDirectoryURL(root: root, account: account)
        try attachmentPrepareDirectory(accountURL)
        return accountURL.appendingPathComponent(
            attachmentDigest(identifier) + ".blob",
            isDirectory: false
        )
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

private func attachmentRemoveLegacyStorage(applicationSupportURL: URL) throws {
    let fileManager = FileManager.default
    let plaintextStagingURL = applicationSupportURL.appendingPathComponent(
        "attachment-staging",
        isDirectory: true
    )
    try attachmentRemoveIfPresent(plaintextStagingURL, fileManager: fileManager)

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
