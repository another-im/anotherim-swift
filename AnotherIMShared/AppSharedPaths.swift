import Foundation

// MARK: - Shared paths
/// Where the app and its Notification Service Extension keep files: the
/// app-group container, so both see them.
///
/// `tacky/another-im-ios/{config,data,cache}` is the backend's profile
/// (ONE-CLIENT.md §0.8, TackyConfiguration); `anotherim/` is the app's own
/// (logs, the attachment cache, the mute mirror). The storage generation
/// marker wipes what an older app left: the FFI crate's per-account SQLCipher
/// files and the vault are not read (TACKY-MIGRATION.md §5, D1), and a
/// fresh backend store takes their place.
enum AppSharedPaths {
    private static let applicationSupportDirectoryName = "anotherim"
    private static let tackyDirectoryName = "tacky"
    private static let tackyProductName = "another-im-ios"
    private static let storageGeneration = "tacky-v1"
    private static let storageGenerationFileName = "storage-generation"
    private static let muteMirrorFileName = "mutes.json"
    private static let attachmentsDirectoryName = "attachments"

    static func containerURL() throws -> URL {
        let fileManager = FileManager.default
        if
            let appGroupIdentifier = AppSharedConfiguration.appGroupIdentifier,
            let appGroupURL = fileManager.containerURL(forSecurityApplicationGroupIdentifier: appGroupIdentifier)
        // swiftlint:disable:next opening_brace
        {
            return appGroupURL
        }
        return try fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
    }

    /// The app's own directory (`<container>/anotherim`).
    static func applicationSupportURL() throws -> URL {
        let url = try containerURL().appendingPathComponent(applicationSupportDirectoryName, isDirectory: true)
        try createProtectedDirectory(at: url)
        return url
    }

    /// The backend's profile root (`<container>/tacky/another-im-ios`).
    static func tackyRootURL() throws -> URL {
        let url = try containerURL()
            .appendingPathComponent(tackyDirectoryName, isDirectory: true)
            .appendingPathComponent(tackyProductName, isDirectory: true)
        try createProtectedDirectory(at: url)
        return url
    }

    /// Where the app keeps the files it downloads (the attachment cache).
    static func attachmentsRootURL() throws -> URL {
        let url = try applicationSupportURL().appendingPathComponent(attachmentsDirectoryName, isDirectory: true)
        try createProtectedDirectory(at: url)
        return url
    }

    /// The mute mirror (NOTIFY.md §2): `{ "<acc>": { "<jid>": "<until>" } }`,
    /// written by the app from the chat list and read by the extension so a
    /// muted chat's push is shown silent. `until` is `never` or RFC 3339.
    static func muteMirrorURL() throws -> URL {
        try applicationSupportURL().appendingPathComponent(muteMirrorFileName)
    }

    /// Wipe what an older storage generation left, once. Returns whether it
    /// did; the caller then also forgets the device key.
    ///
    /// A backend profile that already holds data is this generation's, marker
    /// or not: wiping around it would reset the device key its PIN slot is
    /// bound to and lock the user out of their own history. Then only the
    /// marker is written.
    @discardableResult
    static func prepareCurrentStorage(container override: URL? = nil) throws -> Bool {
        let fileManager = FileManager.default
        let container = try override ?? containerURL()
        let applicationSupportURL = container.appendingPathComponent(applicationSupportDirectoryName, isDirectory: true)
        let markerURL = applicationSupportURL.appendingPathComponent(storageGenerationFileName)
        let currentGeneration = try? String(contentsOf: markerURL, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard currentGeneration != storageGeneration else {
            return false
        }

        let profileData = container
            .appendingPathComponent(tackyDirectoryName, isDirectory: true)
            .appendingPathComponent(tackyProductName, isDirectory: true)
            .appendingPathComponent("data", isDirectory: true)
        if let held = try? fileManager.contentsOfDirectory(atPath: profileData.path), !held.isEmpty {
            try createProtectedDirectory(at: applicationSupportURL)
            try storageGeneration.write(to: markerURL, atomically: true, encoding: .utf8)
            try protectItem(at: markerURL)
            return false
        }

        if fileManager.fileExists(atPath: applicationSupportURL.path) {
            let items = try fileManager.contentsOfDirectory(at: applicationSupportURL, includingPropertiesForKeys: nil)
            for item in items {
                try fileManager.removeItem(at: item)
            }
        }
        try createProtectedDirectory(at: applicationSupportURL)
        try storageGeneration.write(to: markerURL, atomically: true, encoding: .utf8)
        try protectItem(at: markerURL)
        return true
    }

    private static func createProtectedDirectory(at url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try protectItem(at: url)
    }

    private static func protectItem(at url: URL) throws {
        try FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: url.path
        )
    }
}

// MARK: - The mute mirror

/// The mute list as the extension reads it (NOTIFY.md §2, the JS `mutes`
/// object store): a muted chat's notice is shown silent, never dropped,
/// since the push promised a visible notice.
struct AppMuteMirror: Codable, Equatable, Sendable {
    /// account → chat → `never` or an RFC 3339 instant.
    var accounts: [String: [String: String]] = [:]

    static func load() -> AppMuteMirror {
        guard let url = try? AppSharedPaths.muteMirrorURL(),
              let data = try? Data(contentsOf: url),
              let mirror = try? JSONDecoder().decode(AppMuteMirror.self, from: data)
        else {
            return AppMuteMirror()
        }
        return mirror
    }

    func save() throws {
        let url = try AppSharedPaths.muteMirrorURL()
        let data = try JSONEncoder().encode(self)
        try data.write(to: url, options: [.atomic])
        try? FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: url.path
        )
    }

    /// Whether a chat is muted now: listed, and its instant not yet passed.
    func isMuted(account: String, jid: String, at now: Date = Date()) -> Bool {
        guard let until = accounts[account.lowercased()]?[jid.lowercased()] else { return false }
        if until == "never" || until.isEmpty { return true }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        guard let date = formatter.date(from: until) else { return true }
        return date > now
    }

    mutating func set(account: String, jid: String, until: String?) {
        let acc = account.lowercased()
        let chat = jid.lowercased()
        if let until {
            accounts[acc, default: [:]][chat] = until.isEmpty ? "never" : until
        } else {
            accounts[acc]?[chat] = nil
            if accounts[acc]?.isEmpty == true {
                accounts[acc] = nil
            }
        }
    }
}
