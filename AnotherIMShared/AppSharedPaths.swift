import Foundation

// MARK: - Shared paths
/// Where the app and its Notification Service Extension keep files: the
/// app-group container, so both see them -- except the backend's profile.
///
/// `anotherim/` in the container is the app's own (logs, the attachment
/// cache, the mute mirror). The backend's profile,
/// `libtacky/another-im-ios/{config,data,cache}` (ONE-CLIENT.md §0.8,
/// TackyConfiguration), is in the app's **own** Application Support and not
/// in the container (review 2026-09-29, H1): taco holds an exclusive lock on
/// its config directory for its whole life and every SQLCipher connection
/// keeps WAL `-shm` locks open, and iOS terminates a suspending process that
/// holds file or SQLite locks in an app-group container (0xdead10cc) -- every
/// trip to the background was a kill. The extension never reads the profile
/// (TACKY-MIGRATION.md D6), so nothing is lost by it being private. A
/// profile an older build left in the container is moved across once
/// (`moveLegacyProfile`). The profile is also excluded from backups (review
/// 2026-09-29, M3): its PIN slot is bound to a device key that never leaves
/// this device (`AppDeviceKey`, `ThisDeviceOnly`), so a restored copy is a
/// store no PIN can open. The storage generation
/// marker wipes what an older app left: the FFI crate's per-account SQLCipher
/// files and the vault are not read (TACKY-MIGRATION.md §5, D1), and a
/// fresh backend store takes their place.
enum AppSharedPaths {
    private static let applicationSupportDirectoryName = "anotherim"
    /// Where an older build kept the profile, in the container.
    private static let legacyTackyDirectoryName = "tacky"
    /// The profile's root in the app's own Application Support (appdirs' `libtacky`).
    private static let tackyDirectoryName = "libtacky"
    private static let tackyProductName = "another-im-ios"
    private static let storageGeneration = "tacky-v1"
    private static let storageGenerationFileName = "storage-generation"
    private static let muteMirrorFileName = "mutes.json"
    private static let unreadMirrorFileName = "unread.json"
    private static let pushTagsFileName = "push-tags.json"
    private static let attachmentsDirectoryName = "attachments"

    static func containerURL() throws -> URL {
        let fileManager = FileManager.default
        if
            let appGroupIdentifier = AppSharedConfiguration.appGroupIdentifier,
            let appGroupURL = fileManager.containerURL(forSecurityApplicationGroupIdentifier: appGroupIdentifier)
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

    /// The app's own Application Support, which the extension cannot see.
    static func privateApplicationSupportURL() throws -> URL {
        try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
    }

    /// The backend's profile root (`<the app's Application Support>/libtacky/another-im-ios`),
    /// out of the backups.
    static func tackyRootURL(base override: URL? = nil) throws -> URL {
        let url = try profileURL(base: override ?? privateApplicationSupportURL())
        try createProtectedDirectory(at: url)
        try excludeFromBackup(url)
        return url
    }

    private static func profileURL(base: URL) -> URL {
        base.appendingPathComponent(tackyDirectoryName, isDirectory: true)
            .appendingPathComponent(tackyProductName, isDirectory: true)
    }

    /// Move a profile an older build kept in the container
    /// (`<container>/tacky/another-im-ios`) to the private one, once: only
    /// when the private one does not exist yet, so a profile is never
    /// overwritten. Returns whether it moved one.
    @discardableResult
    static func moveLegacyProfile(container: URL? = nil, base: URL? = nil) throws -> Bool {
        let fileManager = FileManager.default
        let legacy = try (container ?? containerURL())
            .appendingPathComponent(legacyTackyDirectoryName, isDirectory: true)
            .appendingPathComponent(tackyProductName, isDirectory: true)
        let target = try profileURL(base: base ?? privateApplicationSupportURL())
        guard fileManager.fileExists(atPath: legacy.path), !fileManager.fileExists(atPath: target.path) else {
            return false
        }
        try fileManager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fileManager.moveItem(at: legacy, to: target)
        try? protectItem(at: target)
        try? excludeFromBackup(target)
        // The empty `tacky/` it leaves goes too; anything else in it stays.
        let parent = legacy.deletingLastPathComponent()
        if (try? fileManager.contentsOfDirectory(atPath: parent.path))?.isEmpty == true {
            try? fileManager.removeItem(at: parent)
        }
        return true
    }

    /// Kept out of the device's backups: an atomic write makes a new file, so it is said after each one.
    static func excludeFromBackup(_ url: URL) throws {
        var url = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
    }

    /// Where the app keeps the files it downloads (the attachment cache): closed while the phone is locked
    /// (`AttachmentStore`), so its class is not insisted on then.
    static func attachmentsRootURL() throws -> URL {
        let url = try applicationSupportURL().appendingPathComponent(attachmentsDirectoryName, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: url.path)
        return url
    }

    /// The mute mirror (NOTIFY.md §2): `{ "<acc>": { "<jid>": "<until>" } }`,
    /// written by the app from the chat list and read by the extension so a
    /// muted chat's push is shown silent. `until` is `never` or RFC 3339.
    static func muteMirrorURL() throws -> URL {
        try applicationSupportURL().appendingPathComponent(muteMirrorFileName)
    }

    static func unreadMirrorURL() throws -> URL {
        try applicationSupportURL().appendingPathComponent(unreadMirrorFileName)
    }

    /// Up to when each chat was told of (`AppToldMirror`), a file for each of its two writers.
    static func toldMirrorURL(_ writer: String) throws -> URL {
        try applicationSupportURL().appendingPathComponent("told-\(writer).json")
    }

    /// The tags of the accounts registered at push.another.im's public path (`AppPushTags`).
    static func pushTagsURL() throws -> URL {
        try applicationSupportURL().appendingPathComponent(pushTagsFileName)
    }

    /// Wipe what an older storage generation left, once. Returns whether it
    /// did; the caller then also forgets the device key.
    ///
    /// A backend profile that already holds data is this generation's, marker
    /// or not: wiping around it would reset the device key its PIN slot is
    /// bound to and lock the user out of their own history. Then only the
    /// marker is written.
    @discardableResult
    static func prepareCurrentStorage(container override: URL? = nil, base: URL? = nil) throws -> Bool {
        let fileManager = FileManager.default
        let container = try override ?? containerURL()
        let base = try base ?? privateApplicationSupportURL()
        try moveLegacyProfile(container: container, base: base)
        let applicationSupportURL = container.appendingPathComponent(applicationSupportDirectoryName, isDirectory: true)
        let markerURL = applicationSupportURL.appendingPathComponent(storageGenerationFileName)
        let currentGeneration = try? String(contentsOf: markerURL, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard currentGeneration != storageGeneration else {
            return false
        }

        let profileData = profileURL(base: base).appendingPathComponent("data", isDirectory: true)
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
    /// account → the bare JIDs of its group chats, so a push from
    /// `room@service/nick` is told from a contact's full JID; `nil` in a
    /// file written before rooms were listed.
    var rooms: [String: [String]]?
    /// Settings' Mute all: every chat of every account silent, `never` or
    /// an RFC 3339 instant; `nil` when off. This device's only, never sent
    /// to the server, so the chats' own mutes, which sync, stay as they are.
    var all: String?
    /// account → the rooms whose mute lets mentions through (ChatEntry.notify
    /// `mentions`: Mentions only), so a push that is a mention rings there;
    /// `nil` in a file written before levels were mirrored, where every
    /// mute silences.
    var mentions: [String: [String]]?

    /// Whether Mute all holds now: set, and its instant not yet passed.
    func isAllMuted(at now: Date = Date()) -> Bool {
        guard let all else { return false }
        return Self.holds(all, at: now)
    }

    /// When Mute all ends; `nil` when it is off or for ever.
    var allMutedUntil: Date? {
        guard let all, all != "never" else { return nil }
        return Self.date(all)
    }

    /// Whether a bare JID is one of the accounts' group chats.
    func isRoom(_ jid: String) -> Bool {
        let bare = jid.lowercased()
        return rooms?.values.contains { $0.contains(bare) } ?? false
    }

    mutating func setRooms(account: String, _ jids: [String]) {
        var all = rooms ?? [:]
        let list = Array(Set(jids.map { $0.lowercased() })).sorted()
        // an empty list is kept: no rooms, where no list is not known (`roomsAreSilent`)
        all[account.lowercased()] = list
        rooms = all
    }

    /// Whether no message in any of the account's group chats would alert:
    /// it has none, or each is muted, mentions too. No when its rooms are
    /// not known.
    func roomsAreSilent(account: String, at now: Date = Date()) -> Bool {
        guard let list = rooms?[account.lowercased()] else { return false }
        return isAllMuted(at: now) || list.allSatisfy {
            isMuted(account: account, jid: $0, at: now) && !letsMentionsThrough(account: account, jid: $0)
        }
    }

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
        try? AppSharedPaths.excludeFromBackup(url)
    }

    /// Whether a chat is muted now: listed, and its instant not yet passed.
    func isMuted(account: String, jid: String, at now: Date = Date()) -> Bool {
        guard let until = accounts[account.lowercased()]?[jid.lowercased()] else { return false }
        return Self.holds(until, at: now)
    }

    /// Whether a mute that lasts `until` (`never` or RFC 3339) holds now.
    private static func holds(_ until: String, at now: Date) -> Bool {
        if until == "never" || until.isEmpty { return true }
        guard let date = date(until) else { return true }
        return date > now
    }

    private static func date(_ stamp: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: stamp)
    }

    /// Turn Mute all on for `seconds` from now, for ever (`nil`), or off.
    mutating func setAll(seconds: Int?, on: Bool, now: Date = Date()) {
        guard on else {
            all = nil
            return
        }
        guard let seconds else {
            all = "never"
            return
        }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        all = formatter.string(from: now.addingTimeInterval(TimeInterval(seconds)))
    }

    /// Mute a chat until `until` (`never`, "" or RFC 3339), or unmute it
    /// (`nil`); `mentions` lets a room's mentions through the mute.
    mutating func set(account: String, jid: String, until: String?, mentions letThrough: Bool = false) {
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
        var through = mentions ?? [:]
        var list = Set(through[acc] ?? [])
        if until != nil, letThrough {
            list.insert(chat)
        } else {
            list.remove(chat)
        }
        through[acc] = list.isEmpty ? nil : list.sorted()
        mentions = through.isEmpty ? nil : through
    }

    /// Whether a muted chat lets mentions through (Mentions only).
    func letsMentionsThrough(account: String, jid: String) -> Bool {
        mentions?[account.lowercased()]?.contains(jid.lowercased()) ?? false
    }

    /// Forget an account's mutes, its rooms' levels with them.
    mutating func clear(account: String) {
        let acc = account.lowercased()
        accounts[acc] = nil
        mentions?[acc] = nil
        if mentions?.isEmpty == true {
            mentions = nil
        }
    }
}

// MARK: - The unread mirror

/// the app icon's count by chat thread (`AppPushThread`): the app writes it from the chat list,
/// the push extension sets its chat's count, so the icon counts while the app is not running
struct AppUnreadMirror: Codable, Equatable, Sendable {
    var chats: [String: Int] = [:]

    var total: Int {
        chats.values.reduce(0) { sum, count in
            let (added, overflow) = sum.addingReportingOverflow(max(count, 0))
            return overflow ? Int.max : added
        }
    }

    mutating func set(_ thread: String, _ count: Int) {
        chats[thread] = count > 0 ? count : nil
    }

    static func load() -> AppUnreadMirror {
        guard let url = try? AppSharedPaths.unreadMirrorURL(),
              let data = try? Data(contentsOf: url),
              let mirror = try? JSONDecoder().decode(AppUnreadMirror.self, from: data)
        else {
            return AppUnreadMirror()
        }
        return mirror
    }

    func save() throws {
        let url = try AppSharedPaths.unreadMirrorURL()
        try JSONEncoder().encode(self).write(to: url, options: [.atomic])
        try? FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: url.path
        )
        try? AppSharedPaths.excludeFromBackup(url)
    }
}
