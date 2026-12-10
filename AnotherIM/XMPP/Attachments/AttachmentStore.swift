import CryptoKit
import Foundation

/// The on-disk attachment cache (TACKY-MIGRATION.md D5): the plaintext of
/// every attachment this device fetched or sent, one directory per file,
/// keyed by the SHA-256 of the file's `https://` URL so two messages quoting
/// the same share hold one copy, under one directory per account.
///
///     <root>/<sha256(account)>/<sha256(https url)>/content/<name>
///                                                  /preview.jpg
///                                                  /meta.json
///
/// An `aesgcm://` share is decrypted on the way in and kept plain: the
/// directory sits under `complete` data protection (its files cannot be read
/// or written while the phone is locked), is excluded from backups, and
/// lives beside the backend's own store; the key of a share stays in the
/// message row. A download lands in a `.part` file in the account's
/// directory and is moved in atomically. A file on its way out is the
/// reader's own pick, not the cache: its copies sit in the account's
/// `outgoing` directory, open until the first unlock as the pick itself is,
/// so an upload goes on with the phone locked.
actor AttachmentStore {
    struct Metadata: Codable, Equatable, Sendable {
        let url: String
        let name: String
        let mediaType: String
        let byteCount: Int64
        let storedAt: Date
    }

    private let rootURL: URL

    init(rootURL: URL) throws {
        self.rootURL = rootURL
        try Self.prepareDirectory(rootURL)
    }

    // MARK: - Keys

    /// The cache key of a row's URL: its `https://` form, fragment off.
    nonisolated static func key(for url: String) -> String {
        let httpsForm: String
        if url.lowercased().hasPrefix("aesgcm://") {
            let rest = url.dropFirst("aesgcm://".count)
            httpsForm = "https://" + (rest.split(separator: "#", maxSplits: 1).first.map(String.init) ?? "")
        } else if let hash = url.firstIndex(of: "#") {
            httpsForm = String(url[..<hash])
        } else {
            httpsForm = url
        }
        return Self.digest(httpsForm)
    }

    // MARK: - Reading

    /// The plaintext file, when the store has it.
    func fileURL(key: String, account: BareJID) -> URL? {
        let contentURL = directoryURL(key: key, account: account).appendingPathComponent("content", isDirectory: true)
        // hidden files too: the folder holds the one file, and a share named `.env` is that file
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: contentURL,
            includingPropertiesForKeys: [.isRegularFileKey]
        ) else {
            return nil
        }
        return entries.first
    }

    func previewURL(key: String, account: BareJID) -> URL? {
        let url = directoryURL(key: key, account: account).appendingPathComponent("preview.jpg", isDirectory: false)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func metadata(key: String, account: BareJID) -> Metadata? {
        let url = directoryURL(key: key, account: account).appendingPathComponent("meta.json", isDirectory: false)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Metadata.self, from: data)
    }

    func contains(key: String, account: BareJID) -> Bool {
        fileURL(key: key, account: account) != nil
    }

    // MARK: - Writing

    /// A fresh `.part` path in the account's directory for a download in flight.
    func temporaryURL(account: BareJID) throws -> URL {
        let accountURL = accountDirectoryURL(account)
        try Self.prepareDirectory(accountURL)
        return accountURL.appendingPathComponent(UUID().uuidString.lowercased() + ".part", isDirectory: false)
    }

    /// The same for a file on its way out, where a locked phone can still read and write it.
    func outgoingURL(account: BareJID) throws -> URL {
        let directory = outgoingDirectoryURL(account)
        try Self.prepareDirectory(accountDirectoryURL(account))
        try Self.prepareDirectory(directory, protection: .completeUntilFirstUserAuthentication)
        return directory.appendingPathComponent(UUID().uuidString.lowercased() + ".part", isDirectory: false)
    }

    func removeTemporary(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
    }

    /// Move a finished plaintext file in under its name; replaces what was there.
    @discardableResult
    func install(fileAt sourceURL: URL, key: String, account: BareJID, url: String, name: String, mediaType: String) throws -> URL {
        let directory = directoryURL(key: key, account: account)
        let contentURL = directory.appendingPathComponent("content", isDirectory: true)
        try? FileManager.default.removeItem(at: contentURL)
        try Self.prepareDirectory(directory)
        try Self.prepareDirectory(contentURL)
        let fileName = AttachmentNaming.sanitizedName(name) ?? "attachment.bin"
        let destinationURL = contentURL.appendingPathComponent(fileName, isDirectory: false)
        try FileManager.default.moveItem(at: sourceURL, to: destinationURL)
        try Self.protect(destinationURL)
        let byteCount = (try? FileManager.default.attributesOfItem(atPath: destinationURL.path)[.size] as? NSNumber)?.int64Value ?? 0
        let metadata = Metadata(url: url, name: fileName, mediaType: mediaType, byteCount: byteCount, storedAt: Date())
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let metadataURL = directory.appendingPathComponent("meta.json", isDirectory: false)
        try encoder.encode(metadata).write(to: metadataURL, options: .atomic)
        try Self.protect(metadataURL)
        return destinationURL
    }

    /// The same, from bytes in memory.
    @discardableResult
    func install(data: Data, key: String, account: BareJID, url: String, name: String, mediaType: String) throws -> URL {
        let temporary = try temporaryURL(account: account)
        try data.write(to: temporary, options: .atomic)
        do {
            return try install(fileAt: temporary, key: key, account: account, url: url, name: name, mediaType: mediaType)
        } catch {
            removeTemporary(temporary)
            throw error
        }
    }

    @discardableResult
    func installPreview(_ data: Data, key: String, account: BareJID) throws -> URL {
        let directory = directoryURL(key: key, account: account)
        try Self.prepareDirectory(directory)
        let url = directory.appendingPathComponent("preview.jpg", isDirectory: false)
        try data.write(to: url, options: .atomic)
        try Self.protect(url)
        return url
    }

    // MARK: - Removing

    func remove(key: String, account: BareJID) {
        try? FileManager.default.removeItem(at: directoryURL(key: key, account: account))
    }

    func removeAccount(_ account: BareJID) {
        try? FileManager.default.removeItem(at: accountDirectoryURL(account))
    }

    /// Drop the `.part` files a killed download left behind.
    func pruneTemporaryFiles(account: BareJID) {
        let accountURL = accountDirectoryURL(account)
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: accountURL,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return
        }
        for url in urls where url.pathExtension == "part" {
            try? FileManager.default.removeItem(at: url)
        }
        try? FileManager.default.removeItem(at: outgoingDirectoryURL(account))
    }

    // MARK: - Protection

    /// Files kept by a build that left the cache open after the first unlock are closed with the rest, once:
    /// every file and directory but the outgoing ones. Only with the phone unlocked; `false` when something
    /// did not take the class, to be tried again.
    @discardableResult
    func raiseProtection() -> Bool {
        let marker = rootURL.appendingPathComponent(Self.raisedMarkerName, isDirectory: false)
        let fileManager = FileManager.default
        guard !fileManager.fileExists(atPath: marker.path) else { return true }
        guard let enumerator = fileManager.enumerator(at: rootURL, includingPropertiesForKeys: [.isDirectoryKey]) else { return false }
        var raised = true
        for case let url as URL in enumerator {
            if url.lastPathComponent == Self.outgoingDirectoryName {
                enumerator.skipDescendants()
                continue
            }
            do {
                try Self.protect(url)
            } catch {
                raised = false
            }
        }
        return raised && fileManager.createFile(atPath: marker.path, contents: nil, attributes: [.protectionKey: FileProtectionType.complete])
    }

    /// Bytes on disk under this account, for a settings row.
    func byteCount(account: BareJID) -> Int64 {
        guard let enumerator = FileManager.default.enumerator(
            at: accountDirectoryURL(account),
            includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return 0
        }
        var total: Int64 = 0
        for case let url as URL in enumerator {
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            total += Int64(size)
        }
        return total
    }

    // MARK: - Paths

    private func accountDirectoryURL(_ account: BareJID) -> URL {
        rootURL.appendingPathComponent(Self.digest(account.rawValue), isDirectory: true)
    }

    private func outgoingDirectoryURL(_ account: BareJID) -> URL {
        accountDirectoryURL(account).appendingPathComponent(Self.outgoingDirectoryName, isDirectory: true)
    }

    private func directoryURL(key: String, account: BareJID) -> URL {
        accountDirectoryURL(account).appendingPathComponent(key, isDirectory: true)
    }

    private nonisolated static func digest(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }

    private static let outgoingDirectoryName = "outgoing"
    private static let raisedMarkerName = ".protection-complete"

    /// only the directory itself is insisted on: one that is there keeps its class when the phone is locked
    private static func prepareDirectory(_ url: URL, protection: FileProtectionType = .complete) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.protectionKey: protection])
        try? FileManager.default.setAttributes([.protectionKey: protection], ofItemAtPath: url.path)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var mutableURL = url
        try? mutableURL.setResourceValues(values)
    }

    private static func protect(_ url: URL) throws {
        try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: url.path)
    }
}
