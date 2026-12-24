import Foundation

/// The title of a pushed message (GROUPCHATS-SPEC.md §3.6): the sender as
/// the push names them, or, for a group, "nick · group" when the sender is
/// an occupant of a room the account keeps (`room@service/nick`). A server
/// may put a contact's full JID there too, so only a known room counts.
enum AppPushTitle {
    static func title(forSender sender: String, isRoom: (String) -> Bool) -> String {
        let trimmed = sender.withoutInvisibleControls.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let slash = trimmed.firstIndex(of: "/"), trimmed[..<slash].contains("@"), isRoom(String(trimmed[..<slash])) else {
            return trimmed
        }
        let nick = String(trimmed[trimmed.index(after: slash)...])
        let room = String(trimmed[..<slash])
        let name = room.split(separator: "@", maxSplits: 1).first.map(String.init) ?? room
        return nick.isEmpty ? name : "\(nick) · \(name)"
    }

    /// A message push's title (mod_apush's summary): in a room "nick · room",
    /// the room by its bookmark name; else the roster's name for the
    /// contact, or the address's local part, as the web client's notice does.
    static func title(for summary: AppPushSummary, isRoom: (String) -> Bool) -> String {
        if let nick = summary.nick {
            let room = summary.name ?? localPart(summary.chat)
            return "\(nick) · \(room)".withoutInvisibleControls
        }
        if let name = summary.name { return name.withoutInvisibleControls }
        if summary.chat.contains("/") { return title(forSender: summary.chat, isRoom: isRoom) }
        return localPart(summary.chat).withoutInvisibleControls
    }

    /// "1 new message", "3 new messages": what came, never what it said.
    static func body(count: Int) -> String {
        count <= 1
            ? String(localized: "Push.newMessage", defaultValue: "1 new message")
            : String(localized: "Push.newMessages", defaultValue: "\(count) new messages")
    }

    /// A call told by a notice, where no PushKit token is registered (`PublicPush`): the caller as a message's
    /// sender, by the roster's name or the address's local part.
    static func callTitle(_ call: AppCallPush) -> String {
        (call.name ?? localPart(AppPushThread.bareJID(call.sender))).withoutInvisibleControls
    }

    static func callBody(video: Bool) -> String {
        video
            ? String(localized: "Push.videoCall", defaultValue: "Incoming video call")
            : String(localized: "Push.call", defaultValue: "Incoming call")
    }

    /// A push that says neither who wrote nor how many: its server has no mod_apush.
    static func senderlessBody() -> String {
        String(localized: "Push.someMessage", defaultValue: "New message")
    }

    /// A contact request's body, with the line it carried.
    static func contactRequestBody(_ line: String) -> String {
        let text = line.withoutInvisibleControls.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return text.isEmpty
            ? String(localized: "Push.contactRequest", defaultValue: "Wants to be your contact")
            : String(localized: "Push.contactRequestSaying", defaultValue: "Wants to be your contact: \(text)")
    }

    private static func localPart(_ jid: String) -> String {
        let bare = jid.split(separator: "/", maxSplits: 1).first.map(String.init) ?? jid
        return bare.split(separator: "@", maxSplits: 1).first.map(String.init) ?? bare
    }
}

/// A call's notice (`NotificationService.showCall`) carries its session, so the call's end finds it.
enum AppPushCallNotice {
    static let sessionKey = "anotherimCall"

    static func identifiers(of sessionID: String, in delivered: [(identifier: String, userInfo: [AnyHashable: Any])]) -> [String] {
        guard !sessionID.isEmpty else { return [] }
        return delivered.filter { $0.userInfo[sessionKey] as? String == sessionID }.map(\.identifier)
    }
}
