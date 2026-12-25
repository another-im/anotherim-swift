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
/// missed calls told of). A chat is named by its notices' thread
/// (`AppPushThread`), as the unread mirror names it.
struct AppToldMirror: Codable, Equatable, Sendable {
    enum Writer: String, Sendable {
        case push
        case app
    }

    /// thread -> seconds since 1970
    var chats: [String: Double] = [:]
    /// thread -> when that was noted: a message may be older than what is kept
    var noted: [String: Double] = [:]
    /// thread -> up to when it was rung for, 0 for never; only where the last push came without a sound
    var rung: [String: Double] = [:]
    /// a missed call's notice (`LocalNotice.identifier(missedCall:thread:)`) -> when it was told
    var calls: [String: Double] = [:]

    /// What is kept: a chat told of nothing new for this long is read or forgotten.
    static let kept: TimeInterval = 30 * 24 * 3600
    static let mostChats = 500
    static let mostCalls = 100

    init() {}

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        chats = try container.decodeIfPresent([String: Double].self, forKey: .chats) ?? [:]
        noted = try container.decodeIfPresent([String: Double].self, forKey: .noted) ?? [:]
        rung = try container.decodeIfPresent([String: Double].self, forKey: .rung) ?? [:]
        calls = try container.decodeIfPresent([String: Double].self, forKey: .calls) ?? [:]
    }

    func told(_ thread: String) -> Date? {
        chats[thread].map(Date.init(timeIntervalSince1970:))
    }

    /// Whether the last push of `thread` came without a sound.
    func isSilent(_ thread: String) -> Bool {
        rung[thread] != nil
    }

    /// Up to when `thread` was told of with a sound.
    func rang(_ thread: String) -> Date? {
        (rung[thread] ?? chats[thread]).map(Date.init(timeIntervalSince1970:))
    }

    /// `thread` was told of up to `date`; an earlier date than the one kept changes nothing. Whether it changed.
    @discardableResult
    mutating func note(_ thread: String, at date: Date, rings: Bool = true, now: Date = Date()) -> Bool {
        let seconds = date.timeIntervalSince1970
        guard seconds > chats[thread] ?? -.infinity else { return false }
        rung[thread] = rings ? nil : rung[thread] ?? chats[thread] ?? 0
        chats[thread] = seconds
        noted[thread] = now.timeIntervalSince1970
        return true
    }

    func toldCall(_ identifier: String) -> Bool {
        calls[identifier] != nil
    }

    mutating func noteCall(_ identifier: String, at date: Date) {
        calls[identifier] = date.timeIntervalSince1970
    }

    /// What was told of `account`'s chats and calls goes with it.
    mutating func forget(account: String) {
        let own = AppPushThread.identifier(account: account, chat: "")
        chats = chats.filter { !$0.key.hasPrefix(own) }
        noted = noted.filter { !$0.key.hasPrefix(own) }
        rung = rung.filter { !$0.key.hasPrefix(own) }
        calls = calls.filter { !$0.key.hasPrefix("call|" + own) }
    }

    /// The old entries go, and the oldest of too many.
    mutating func prune(now: Date) {
        let floor = now.timeIntervalSince1970 - Self.kept
        // a file from before `noted` has the message's own time alone
        noted = Self.pruned(chats.merging(noted) { $1 }, floor: floor, most: Self.mostChats)
        chats = chats.filter { noted[$0.key] != nil }
        rung = rung.filter { noted[$0.key] != nil }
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
