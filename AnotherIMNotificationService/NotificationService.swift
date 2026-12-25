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
///
/// An account on a server without our mod_apush (`AppPushTags`) has pushes
/// that say whose they are by a tag and nothing more: "New message" under the
/// account's address (`senderless`).
final class NotificationService: UNNotificationServiceExtension {
    private let logger = AppLogger()

    override func didReceive(_ request: UNNotificationRequest, withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void) {
        logger.store.readSwitch()
        defer { logger.store.flush() }
        #if DEBUG
            AppPushDiagnosticsStore.recordRegularPushReceived()
        #endif

        logger.log(
            "[nse]",
            .trace,
            "notification received",
            ["identifier": request.identifier]
        )

        let tags = AppPushTags.load()
        let tagged = AppPushEnvelope.account(of: request.content.userInfo, tags: tags)
        guard let envelope = AppPushEnvelope.sealed(in: request.content.userInfo, tags: tags) else {
            #if DEBUG
                AppPushDiagnosticsStore.recordRegularDecrypt("missing envelope")
            #endif
            logger.log("[nse]", .warn, "no envelope to believe", [
                "tagged": request.content.userInfo["apushTag"] == nil ? "0" : "1",
                "known": tagged == nil ? "0" : "1"
            ])
            showUnopened(request, tagged: tagged, contentHandler: contentHandler)
            return
        }

        let summary: AppPushSummary
        do {
            let payload = try AppPushEncryption.decryptPayload(envelope)
            // the public path has no PushKit: a call comes here, sealed by a server with a mod_apush of its own
            if case .call(let call) = payload, let tagged, AppPushEnvelope.believes(account: call.account, tagged: tagged) {
                #if DEBUG
                    AppPushDiagnosticsStore.recordRegularDecrypt("success kind=call")
                #endif
                showCall(call, account: tagged, request: request, contentHandler: contentHandler)
                return
            }
            guard case .summary(let value) = payload else {
                #if DEBUG
                    AppPushDiagnosticsStore.recordRegularDecrypt("wrong payload kind=\(payload)")
                #endif
                logger.log("[nse]", .error, "a push other than a message on the alert channel")
                showUnopened(request, tagged: tagged, contentHandler: contentHandler)
                return
            }
            guard AppPushEnvelope.believes(account: value.account, tagged: tagged) else {
                logger.log("[nse]", .error, "a summary that names another account than the push's tag")
                showUnopened(request, tagged: tagged, contentHandler: contentHandler)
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
            logger.log("[nse]", .error, "push payload decryption or parsing failed", error: error)
            showUnopened(request, tagged: tagged, contentHandler: contentHandler)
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
        // private message `room@service/nick`, whose room the mute mirror
        // keys and which has a thread of its own.
        let chat = AppPushThread.bareJID(summary.chat)
        let account = summary.account.lowercased()
        content.threadIdentifier = AppPushThread.identifier(
            account: account, chat: summary.chat, isPrivate: AppPushThread.isPrivate(summary.chat, isRoom: mirror.isRoom)
        )
        // AppPushSound: a mention rings, in a room on Mentions only or a
        // chat on Quiet too; Off, Settings' Mute all and a message sent
        // quietly are silent. An encrypted room's mention is not one here:
        // the push carries no text, and the server cannot see it.
        let rings = AppPushSound.rings(summary, mirror: mirror, account: account, chat: chat)
        if !rings {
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
        content.userInfo[AppNoticeFold.idsKey] = summary.ids
        // the chat is told of up to now: the app, reading the same messages from the archive later, rings for none
        // of them again (`AppToldMirror`), but for a mention only the app can see where this came without a sound;
        // Settings' Mute all is silence for mentions too
        var told = AppToldMirror.load(.push)
        told.note(content.threadIdentifier, at: Date(), rings: rings || mirror.isAllMuted())
        told.prune(now: Date())
        try? told.save(.push)
        fold(content, contentHandler: contentHandler)
    }

    /// A push with no summary to show: as it came, or, when its tag names an
    /// account, that account's senderless notice. One whose tag names no
    /// account here says "New message" under no name and stays quiet: apushd's
    /// alert is a placeholder ("New Message?", with a sound) that nothing
    /// filled in.
    private func showUnopened(
        _ request: UNNotificationRequest,
        tagged: String?,
        contentHandler: @escaping (UNNotificationContent) -> Void
    ) {
        guard let content = request.content.mutableCopy() as? UNMutableNotificationContent else {
            contentHandler(request.content)
            return
        }
        guard let tagged else {
            guard AppPushEnvelope.namesNobody(request.content.userInfo, tags: AppPushTags.load()) else {
                contentHandler(request.content)
                return
            }
            content.title = ""
            content.body = AppPushTitle.senderlessBody()
            // one thread for them all: a newer one replaces the older (`fold`)
            content.threadIdentifier = AppPushThread.senderless(account: "")
            content.sound = nil
            content.interruptionLevel = .passive
            fold(content, contentHandler: contentHandler)
            return
        }
        content.title = tagged
        content.body = AppPushTitle.senderlessBody()
        content.threadIdentifier = AppPushThread.senderless(account: tagged)
        // No sound: a stock server pushes a muted chat's messages like any
        // other and nothing here tells them apart (anotherim-js docs/push.md,
        // "A push that names no chat"). It still lights the screen, unless
        // everything is muted. A newer one replaces the older (`fold`).
        content.sound = nil
        if AppMuteMirror.load().isAllMuted() { content.interruptionLevel = .passive }
        fold(content, contentHandler: contentHandler)
    }

    /// A call that came as an alert: who calls, in the caller's chat's
    /// thread, with the push's sound unless the chat or everything is muted.
    /// It rings nothing; the call's end, a background push, takes it away
    /// (`AppPushCallNotice`).
    private func showCall(
        _ call: AppCallPush,
        account: String,
        request: UNNotificationRequest,
        contentHandler: @escaping (UNNotificationContent) -> Void
    ) {
        guard let content = request.content.mutableCopy() as? UNMutableNotificationContent else {
            contentHandler(request.content)
            return
        }
        let caller = AppPushThread.bareJID(call.sender)
        content.title = AppPushTitle.callTitle(call)
        content.body = AppPushTitle.callBody(video: call.media.contains(.video))
        content.threadIdentifier = AppPushThread.identifier(account: account, chat: caller)
        content.userInfo[AppPushCallNotice.sessionKey] = call.sessionID
        let mirror = AppMuteMirror.load()
        if mirror.isAllMuted() || mirror.isMuted(account: account.lowercased(), jid: caller) {
            content.sound = nil
            content.interruptionLevel = .passive
        }
        contentHandler(content)
    }

    /// AppNoticeFold: the app's own notices of the chat (and a push's of the
    /// same message) give way to this one; a message one of them told of
    /// already keeps its words and comes without a sound.
    private func fold(_ content: UNMutableNotificationContent, contentHandler: @escaping (UNNotificationContent) -> Void) {
        let thread = content.threadIdentifier
        let ids = content.userInfo[AppNoticeFold.idsKey] as? [String] ?? []
        // the system holds both until the handler is called, once, from this one callback
        nonisolated(unsafe) let content = content
        nonisolated(unsafe) let contentHandler = contentHandler
        UNUserNotificationCenter.current().getDeliveredNotifications { [logger] notifications in
            let delivered = notifications.map {
                AppNoticeFold.Delivered(
                    identifier: $0.request.identifier,
                    thread: $0.request.content.threadIdentifier,
                    userInfo: $0.request.content.userInfo,
                    title: $0.request.content.title,
                    body: $0.request.content.body
                )
            }
            let decision = AppNoticeFold.fold(thread: thread, ids: ids, delivered: delivered)
            if let told = decision.told {
                if told.isLocal {
                    content.title = told.title
                    content.body = told.body
                }
                content.sound = nil
                content.interruptionLevel = .passive
                logger.log("[nse]", .trace, "a message told already", ["local": told.isLocal ? "1" : "0"])
            }
            if !decision.remove.isEmpty {
                UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: decision.remove)
            }
            contentHandler(content)
            logger.store.flush()
        }
    }

    override func serviceExtensionTimeWillExpire() {
        logger.log("[nse]", .warn, "service extension time will expire")
        logger.store.flush()
    }
}
