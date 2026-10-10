import UserNotifications

/// The Notification Service Extension: opens mod_apush's envelope
/// (`apushEncrypted`) with the app's X25519 key (AppPushEncryption) and
/// fills in who wrote and how many messages came -- never what they said,
/// which the server does not send. It never runs the backend (TACKY-MIGRATION.md §5, D6: a 24 MB
/// budget), so what it knows about muting comes from the mute mirror the
/// app writes into the app-group container (NOTIFY.md §2, `AppMuteMirror`):
/// a muted chat's notice is delivered **silent** -- no sound, passive
/// interruption -- never dropped, since the push promised a visible notice
/// and a swallowed one becomes the system's generic banner.
///
/// A notice's thread identifier is `<account>|<chat>` (AppPushNotice), so a
/// tap opens that chat and the app can withdraw a chat's notices when its
/// read point moves; the request's identifier is APNs' own, which an
/// extension cannot change. A call (the Mac's way: its APNs token takes
/// calls too) becomes "Incoming call from …" with Answer and Decline; a
/// wake shows nothing.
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

        let payload: AppPushPayload
        do {
            payload = try AppPushEncryption.decryptPayload(envelope)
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

        switch payload {
        case .summary(let summary):
            #if DEBUG
                AppPushDiagnosticsStore.recordRegularDecrypt("success kind=message")
            #endif
            fillMessage(content, summary: summary)
            contentHandler(content)

        case .call(let call):
            #if DEBUG
                AppPushDiagnosticsStore.recordRegularDecrypt("success kind=call id=\(call.sessionID)")
            #endif
            fillCall(content, call: call)
            contentHandler(content)

        case .wake:
            // A wake is a background push (apushd: content-available, no
            // alert), which never reaches this extension; one that came as an
            // alert anyway is handed back empty. With the filtering
            // entitlement (com.apple.developer.usernotifications.filtering,
            // project.yml) that shows nothing; without it the system shows
            // the push's own placeholder.
            #if DEBUG
                AppPushDiagnosticsStore.recordRegularDecrypt("success kind=wake (suppressed)")
            #endif
            logger.log("[nse]", .trace, "wake on the alert channel: nothing to show")
            contentHandler(UNNotificationContent())
        }
    }

    /// Who wrote and how many came, threaded under the chat; a muted chat's
    /// notice is silent.
    private func fillMessage(_ content: UNMutableNotificationContent, summary: AppPushSummary) {
        let mirror = AppMuteMirror.load()
        content.title = AppPushTitle.title(for: summary, isRoom: mirror.isRoom)
        content.body = AppPushTitle.body(count: summary.count)

        // The chat is a contact's or a room's bare JID, or for a room's
        // private message `room@service/nick`, whose room the mute mirror keys.
        let chat = AppPushNotice.bareJID(summary.chat)
        let account = summary.account.lowercased()
        content.threadIdentifier = AppPushNotice.threadIdentifier(account: account, chat: chat)
        if mirror.isMuted(account: account, jid: chat) {
            content.sound = nil
            content.interruptionLevel = .passive
            logger.log("[nse]", .trace, "muted chat: silent notice", ["chat": chat])
        }
    }

    /// A call that came as an alert push (the Mac: `apushCalls: also`):
    /// "Incoming call from …" with Answer and Decline, threaded under the
    /// caller's chat, the call's session id in userInfo so the app can
    /// answer it and withdraw the notice.
    private func fillCall(_ content: UNMutableNotificationContent, call: AppCallPush) {
        let notice = AppPushNotice.callContent(for: call)
        content.title = notice.title
        content.body = notice.body
        content.threadIdentifier = notice.threadIdentifier
        content.categoryIdentifier = notice.categoryIdentifier
        content.userInfo[AppPushNotice.Key.call] = notice.userInfo
        content.interruptionLevel = .active
        #if targetEnvironment(macCatalyst)
            content.sound = .default
        #else
            content.sound = .defaultRingtone
        #endif
        logger.log("[nse]", .trace, "call notice", ["chat": notice.threadIdentifier, "id": call.sessionID])
    }

    override func serviceExtensionTimeWillExpire() {
        logger.log("[nse]", .warn, "service extension time will expire")
        logger.flush()
    }
}
