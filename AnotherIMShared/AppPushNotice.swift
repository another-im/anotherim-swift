import Foundation
import UserNotifications

/// The notices a push becomes, as the extension posts them and the app
/// reads them back: their thread (`<account>|<chat>`, so a tap opens that
/// chat and the app can withdraw a chat's notices), a call's content and
/// its Answer and Decline actions (the Mac, where a call comes as an alert
/// push: there is no PushKit and no CallKit there).
enum AppPushNotice {
    /// The categories the app registers and the extension names.
    enum Category {
        static let call = "anotherim.call"
        static let videoCall = "anotherim.call.video"
    }

    /// The call notice's actions.
    enum Action {
        static let answer = "anotherim.call.answer"
        static let answerVideo = "anotherim.call.answer-video"
        static let decline = "anotherim.call.decline"
    }

    /// What a notice's action asks of a call.
    enum CallResponse: Equatable {
        case answer(video: Bool)
        case decline
        /// The notice itself was clicked: the app opens, the call rings there.
        case open
    }

    /// userInfo keys the extension adds to a call notice.
    enum Key {
        static let call = "anotherimCall"
        static let account = "account"
        static let chat = "chat"
        static let sessionID = "sid"
        static let media = "media"
        static let name = "name"
    }

    // MARK: - Threads

    static func threadIdentifier(account: String, chat: String) -> String {
        "\(account.lowercased())|\(bareJID(chat))"
    }

    /// `(account, chat)` of a thread identifier, nil for anything else.
    static func chat(fromThread thread: String) -> (account: String, chat: String)? {
        let parts = thread.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 2, parts[0].contains("@"), !parts[1].isEmpty else { return nil }
        return (parts[0], parts[1])
    }

    /// The chat a room's private message or a full JID belongs to.
    static func bareJID(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let slash = trimmed.firstIndex(of: "/") else { return trimmed.lowercased() }
        return String(trimmed[..<slash]).lowercased()
    }

    // MARK: - Calls

    /// A call notice's text and routing, from the summary alone.
    struct CallContent: Equatable {
        let title: String
        let body: String
        let threadIdentifier: String
        let categoryIdentifier: String
        let userInfo: [String: String]
    }

    static func callContent(for call: AppCallPush) -> CallContent {
        let video = call.media.contains(.video)
        let caller = call.name ?? localPart(call.sender)
        let title = video
            ? String(localized: "Push.incomingVideoCallFrom", defaultValue: "Incoming video call from \(caller)")
            : String(localized: "Push.incomingCallFrom", defaultValue: "Incoming call from \(caller)")
        let body = video
            ? String(localized: "Push.incomingVideoCall", defaultValue: "Incoming video call")
            : String(localized: "Push.incomingCall", defaultValue: "Incoming call")
        let account = call.account.lowercased()
        let chat = bareJID(call.sender)
        var info = [
            Key.account: account,
            Key.chat: chat,
            Key.sessionID: call.sessionID,
            Key.media: call.media.map(\.rawValue).sorted().joined(separator: ",")
        ]
        if let name = call.name {
            info[Key.name] = name
        }
        return CallContent(
            title: title,
            body: body,
            threadIdentifier: threadIdentifier(account: account, chat: chat),
            categoryIdentifier: video ? Category.videoCall : Category.call,
            userInfo: info
        )
    }

    /// The call a notice's userInfo names, as the extension wrote it.
    static func call(fromUserInfo userInfo: [AnyHashable: Any]) -> AppCallPush? {
        guard let info = userInfo[Key.call] as? [String: String],
              let chat = info[Key.chat], !chat.isEmpty,
              let sid = info[Key.sessionID], !sid.isEmpty
        else { return nil }
        let media = (info[Key.media] ?? "").split(separator: ",").compactMap { AppCallPush.Media(rawValue: String($0)) }
        return AppCallPush(sender: chat, sessionID: sid, media: Set(media), name: info[Key.name], account: info[Key.account] ?? "")
    }

    /// What a notice's action means for its call.
    static func callResponse(actionIdentifier: String) -> CallResponse? {
        switch actionIdentifier {
        case Action.answer: .answer(video: false)
        case Action.answerVideo: .answer(video: true)
        case Action.decline: .decline
        case UNNotificationDefaultActionIdentifier: .open
        default: nil
        }
    }

    /// The call categories: Answer (opens the app), Decline (in the
    /// background); a video call's also Answer with video. Answer on a
    /// video call answers with the camera off.
    static func categories() -> Set<UNNotificationCategory> {
        let answer = UNNotificationAction(
            identifier: Action.answer,
            title: String(localized: "Push.answer", defaultValue: "Answer"),
            options: [.foreground]
        )
        let answerVideo = UNNotificationAction(
            identifier: Action.answerVideo,
            title: String(localized: "Push.answerVideo", defaultValue: "Answer with video"),
            options: [.foreground]
        )
        let decline = UNNotificationAction(
            identifier: Action.decline,
            title: String(localized: "Push.decline", defaultValue: "Decline"),
            options: [.destructive]
        )
        return [
            UNNotificationCategory(identifier: Category.call, actions: [answer, decline], intentIdentifiers: [], options: []),
            UNNotificationCategory(identifier: Category.videoCall, actions: [answerVideo, answer, decline], intentIdentifiers: [], options: [])
        ]
    }

    // MARK: - Withdrawal

    /// Take a chat's delivered notices away: those threaded under it (the
    /// extension cannot change a request's identifier, which is the APNs
    /// one, so the thread is what names the chat).
    static func withdraw(account: String, chat: String, sessionID: String? = nil) {
        let thread = threadIdentifier(account: account, chat: chat)
        UNUserNotificationCenter.current().getDeliveredNotifications { delivered in
            let identifiers = delivered
                .filter { matches($0.request.content, thread: thread, sessionID: sessionID) }
                .map(\.request.identifier)
            guard !identifiers.isEmpty else { return }
            // The shared center again rather than one captured: it is not Sendable.
            UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: identifiers)
        }
    }

    /// Take a call's notice away, whichever chat it is threaded under: the
    /// call was answered, declined or is over.
    static func withdrawCall(sessionID: String) {
        UNUserNotificationCenter.current().getDeliveredNotifications { delivered in
            let identifiers = delivered
                .filter { callSessionID(of: $0.request.content) == sessionID }
                .map(\.request.identifier)
            guard !identifiers.isEmpty else { return }
            UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: identifiers)
        }
    }

    /// The session id of a call notice, nil for any other.
    static func callSessionID(of content: UNNotificationContent) -> String? {
        (content.userInfo[Key.call] as? [String: String])?[Key.sessionID]
    }

    /// Whether a notice is the chat's (and, with `sessionID`, that call's).
    static func matches(_ content: UNNotificationContent, thread: String, sessionID: String?) -> Bool {
        guard content.threadIdentifier == thread else { return false }
        guard let sessionID else { return true }
        return callSessionID(of: content) == sessionID
    }

    private static func localPart(_ jid: String) -> String {
        let bare = bareJID(jid)
        return bare.split(separator: "@", maxSplits: 1).first.map(String.init) ?? bare
    }
}
