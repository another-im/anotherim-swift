import Foundation

/// One notice per chat, whoever posts it (anotherim-js `keyFor`: the page's
/// notice and the push's share the chat's tag and replace each other). The
/// app posts its own notices from the live session (LocalNotices), the
/// extension shows the pushes, and iOS names a pushed notice itself, so the
/// two cannot share an identifier: each, before it shows a chat's notice,
/// takes the chat's other delivered notices away, found by the thread
/// (`AppPushThread`). A notice carries the message's ids (`notify <Notify>`
/// `id` and `server_id`; a push's summary `id` and `archive_id`, the same
/// stanza id and archive id), so a message told already, by the other or
/// twice by the server, is shown again without a sound (Android's
/// PushNotices.told matches a push against them the same way).
enum AppNoticeFold {
    /// `userInfo`: the message's ids, `[String]`
    static let idsKey = "anotherimIDs"
    /// `userInfo`: set on the app's own notices
    static let localKey = "anotherimLocal"
    /// `userInfo`: set on a notice of the app's that only puts a name to what was told already: in front it
    /// goes to the list with no banner
    static let repeatKey = "anotherimRepeat"

    struct Delivered: Equatable, Sendable {
        let identifier: String
        let thread: String
        let ids: [String]
        let isLocal: Bool
        let title: String
        let body: String
        /// when it was delivered, where the system says
        let date: Date?

        init(identifier: String, thread: String, ids: [String], isLocal: Bool, title: String = "", body: String = "", date: Date? = nil) {
            self.identifier = identifier
            self.thread = thread
            self.ids = ids
            self.isLocal = isLocal
            self.title = title
            self.body = body
            self.date = date
        }

        init(identifier: String, thread: String, userInfo: [AnyHashable: Any], title: String, body: String, date: Date? = nil) {
            self.init(
                identifier: identifier,
                thread: thread,
                ids: userInfo[AppNoticeFold.idsKey] as? [String] ?? [],
                isLocal: userInfo[AppNoticeFold.localKey] as? Bool ?? false,
                title: title,
                body: body,
                date: date
            )
        }
    }

    struct Decision: Equatable, Sendable {
        /// the chat's notices to take away
        let remove: [String]
        /// the notice that told of this message already, if one did
        let told: Delivered?
    }

    /// What showing a notice of `thread` about the message `ids` does to
    /// the notices delivered: the thread's go, the one being shown (`keep`)
    /// aside.
    static func fold(thread: String, ids: [String], keep: String? = nil, delivered: [Delivered]) -> Decision {
        let mine = delivered.filter { $0.thread == thread && $0.identifier != keep }
        let wanted = Set(ids.filter { !$0.isEmpty })
        let told = wanted.isEmpty ? nil : delivered.first { $0.thread == thread && !wanted.isDisjoint(with: $0.ids) }
        return Decision(remove: mine.map(\.identifier), told: told)
    }
}
