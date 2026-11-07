import Foundation

/// The app icon's count: unread messages of the chats not muted, by chat
/// thread (`AppPushThread`). The app writes it from the chat list; the
/// notification service extension sets its chat's count from a push (the
/// chat's latest, not a sum) and badges the notice with the total, so the
/// icon counts while the app is not running.
struct AppUnreadMirror: Codable, Equatable, Sendable {
    var chats: [String: Int] = [:]

    var total: Int { chats.values.reduce(0, +) }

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
    }
}
