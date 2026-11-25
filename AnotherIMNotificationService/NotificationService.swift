import UserNotifications

/// The Notification Service Extension: opens mod_apush's envelope
/// (`apushEncrypted`) with the app's X25519 key (AppPushEncryption) and
/// fills in who wrote and how many messages came -- never what they said,
/// which the server does not send. It never runs the backend (TACKY-MIGRATION.md §5, D6: a 24 MB
/// budget), so what it knows about muting comes from the mute mirror the
/// app writes into the app-group container (NOTIFY.md §2, `AppMuteMirror`):
/// a muted chat's notice is delivered **silent** -- no sound, passive
/// interruption -- never dropped, since the push promised a visible notice
/// and a swallowed one becomes the system's generic banner. A push the
/// server flags `mention` rings in a room on Mentions only (AppPushSound).
///
/// Each notice's thread identifier is its chat's (`AppPushThread`,
/// `<account>|<chat>`), so the app can withdraw a chat's notices when its
/// read point moves. The summary names the account and the chat. A chat's
/// pushes carry one `apns-collapse-id`, so a newer notice replaces the
/// older one and its count is the chat's latest, not a sum.
final class NotificationService: UNNotificationServiceExtension {
    private let logger = AppLogger()

    override func didReceive(_ request: UNNotificationRequest, withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void) {
        defer { logger.flush() }
        #if DEBUG
            AppPushDiagnosticsStore.recordRegularPushReceived()
        #endif

        logger.log(
            "[nse]",
            .trace,
            "notification received",
            ["identifier": request.identifier]
        )

        guard let envelope = request.content.userInfo["apushEncrypted"] as? String else {
            #if DEBUG
                AppPushDiagnosticsStore.recordRegularDecrypt("missing envelope")
            #endif
            logger.log("[nse]", .warn, "encrypted envelope missing")
            contentHandler(request.content)
            return
        }

        let summary: AppPushSummary
        do {
            let payload = try AppPushEncryption.decryptPayload(envelope)
            guard case .summary(let value) = payload else {
                #if DEBUG
                    AppPushDiagnosticsStore.recordRegularDecrypt("wrong payload kind=\(payload)")
                #endif
                logger.log("[nse]", .error, "a push other than a message on the alert channel")
                contentHandler(request.content)
                return
            }
            summary = value
            #if DEBUG
                AppPushDiagnosticsStore.recordRegularDecrypt("success kind=summary")
            #endif
        } catch {
            #if DEBUG
                AppPushDiagnosticsStore.recordRegularDecrypt("failed error=\(error)")
            #endif
            logger.log("[nse]", .error, "push payload decryption or parsing failed", ["error": String(describing: error)])
            contentHandler(request.content)
            return
        }

        guard let content = request.content.mutableCopy() as? UNMutableNotificationContent else {
            logger.log("[nse]", .error, "mutable notification content unavailable")
            contentHandler(request.content)
            return
        }

        let mirror = AppMuteMirror.load()
        content.title = AppPushTitle.title(for: summary, isRoom: mirror.isRoom)
        // A contact request (kind subscribe) says so, with their line; its
        // thread is their chat's, where the request is answered.
        content.body = summary.isContactRequest
            ? AppPushTitle.contactRequestBody(summary.requestLine)
            : AppPushTitle.body(count: summary.count)

        // The chat is a contact's or a room's bare JID, or for a room's
        // private message `room@service/nick`, whose room the mute mirror keys.
        let chat = AppPushThread.bareJID(summary.chat)
        let account = summary.account.lowercased()
        content.threadIdentifier = AppPushThread.identifier(account: account, chat: chat)
        // AppPushSound: a mention rings, in a room on Mentions only or a
        // chat on Quiet too; Off, Settings' Mute all and a message sent
        // quietly are silent. An encrypted room's mention is not one here:
        // the push carries no text, and the server cannot see it.
        if !AppPushSound.rings(summary, mirror: mirror, account: account, chat: chat) {
            content.sound = nil
            content.interruptionLevel = .passive
            logger.log("[nse]", .trace, "silent notice", [
                "chat": chat,
                "all": mirror.isAllMuted() ? "1" : "0",
                "mention": summary.isMention ? "1" : "0",
                "silent": summary.isSilent ? "1" : "0",
                "quiet": summary.isQuiet ? "1" : "0"
            ])
        }
        var unread = AppUnreadMirror.load()
        if !summary.isContactRequest, !mirror.isMuted(account: account, jid: chat) {
            unread.set(content.threadIdentifier, summary.count)
            try? unread.save()
        }
        content.badge = NSNumber(value: unread.total)
        contentHandler(content)
    }

    override func serviceExtensionTimeWillExpire() {
        logger.log("[nse]", .warn, "service extension time will expire")
        logger.flush()
    }
}
