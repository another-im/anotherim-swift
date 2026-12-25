import Foundation

/// Up to when each chat's messages were told of, so a message is rung for
/// once: the server's push tells of it while the app is away, and the app
/// reads it again from the archive when it next connects, where libtacky
/// tells of every message still unread (`notify <Notify>`, up to ten a
/// chat). The notice that told of it may be gone by then, replaced by a
/// newer one or cleared by the person, so who told keeps the time.
///
/// Two files in the app-group container, one for each writer, so neither
/// overwrites what the other noted: the notification service extension's
/// (`push`: when a push that names the chat was shown) and the app's own
/// (`app`: the stamp of the newest message its notices told of, and the
/// missed calls told of, the archive walks at work). A chat is named by its notices' thread
/// (`AppPushThread`), as the unread mirror names it.
struct AppToldMirror: Codable, Equatable, Sendable {
    enum Writer: String, Sendable {
        case push
        case app
    }

    /// thread -> seconds since 1970
    var chats: [String: Double] = [:]
    /// a missed call's notice (`LocalNotice.identifier(missedCall:thread:)`) -> when it was told
    var calls: [String: Double] = [:]
    /// the accounts whose archive walk has begun and not yet told what it found: one read back at a start was cut off
    var walks: Set<String> = []

    /// What is kept: a chat silent for this long is read or forgotten.
    static let kept: TimeInterval = 30 * 24 * 3600
    static let mostChats = 500
    static let mostCalls = 100

    init() {}

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        chats = try container.decodeIfPresent([String: Double].self, forKey: .chats) ?? [:]
        calls = try container.decodeIfPresent([String: Double].self, forKey: .calls) ?? [:]
        walks = try container.decodeIfPresent(Set<String>.self, forKey: .walks) ?? []
    }

    func told(_ thread: String) -> Date? {
        chats[thread].map(Date.init(timeIntervalSince1970:))
    }

    /// `thread` was told of up to `date`; an earlier date than the one kept changes nothing. Whether it changed.
    @discardableResult
    mutating func note(_ thread: String, at date: Date) -> Bool {
        let seconds = date.timeIntervalSince1970
        guard seconds > chats[thread] ?? -.infinity else { return false }
        chats[thread] = seconds
        return true
    }

    func toldCall(_ identifier: String) -> Bool {
        calls[identifier] != nil
    }

    mutating func noteCall(_ identifier: String, at date: Date) {
        calls[identifier] = date.timeIntervalSince1970
    }

    /// The old entries go, and the oldest of too many.
    mutating func prune(now: Date) {
        let floor = now.timeIntervalSince1970 - Self.kept
        chats = Self.pruned(chats, floor: floor, most: Self.mostChats)
        calls = Self.pruned(calls, floor: floor, most: Self.mostCalls)
    }

    private static func pruned(_ entries: [String: Double], floor: Double, most: Int) -> [String: Double] {
        let fresh = entries.filter { $0.value >= floor }
        guard fresh.count > most else { return fresh }
        return Dictionary(uniqueKeysWithValues: fresh.sorted { $0.value > $1.value }.prefix(most).map { ($0.key, $0.value) })
    }

    static func load(_ writer: Writer) -> AppToldMirror {
        guard let url = try? AppSharedPaths.toldMirrorURL(writer.rawValue),
              let data = try? Data(contentsOf: url),
              let mirror = try? JSONDecoder().decode(AppToldMirror.self, from: data)
        else {
            return AppToldMirror()
        }
        return mirror
    }

    func save(_ writer: Writer) throws {
        let url = try AppSharedPaths.toldMirrorURL(writer.rawValue)
        try JSONEncoder().encode(self).write(to: url, options: [.atomic])
        try? FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: url.path
        )
        try? AppSharedPaths.excludeFromBackup(url)
    }

    /// Both files gone: a start over leaves no list of who wrote.
    static func erase() {
        for writer in [Writer.push, .app] {
            if let url = try? AppSharedPaths.toldMirrorURL(writer.rawValue) { try? FileManager.default.removeItem(at: url) }
        }
    }
}
