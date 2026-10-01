import UserNotifications

/// The Notification Service Extension: decrypts the fpush envelope with the
/// app's X25519 key (AppPushEncryption) and fills in the sender and how
/// many messages from them are waiting ("alice" / "3 new messages",
/// `AppPushNotice`) -- never a message text, which the push does not
/// carry. It never runs the backend (TACKY-MIGRATION.md §5, D6: a 24 MB
/// budget), so what it knows about muting comes from the mute mirror the
/// app writes into the app-group container (NOTIFY.md §2, `AppMuteMirror`):
/// a muted chat's notice is delivered **silent** -- no sound, passive
/// interruption -- never dropped, since the push promised a visible notice
/// and a swallowed one becomes the system's generic banner.
///
/// Notification identifiers are `<account>|<chat>|<request id>` and the
/// thread identifier `<account>|<chat>`, so the app can withdraw a chat's
/// notices when its read point moves (the chat screen removes delivered
/// notifications whose identifier starts with `<account>|<chat>|`). The
/// XEP-0357 summary names only the sender, not the account, so the chat is
/// matched across every account of the mirror and the account part is the
/// first one it is muted in, else empty.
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

        guard let envelope = request.content.userInfo["fpushEncrypted"] as? String else {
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
                    AppPushDiagnosticsStore.recordRegularDecrypt("wrong payload kind=call")
                #endif
                logger.log("[nse]", .error, "call payload received on regular push channel")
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

        // Sender and count only: the summary carries no message text, and a
        // body from an older server is never shown.
        let notice = AppPushNotice.text(for: summary)
        content.title = notice.title
        content.body = notice.body

        // The chat is the sender's bare JID (a 1:1 push); a room's push
        // would name the room.
        let chat = Self.bareJID(summary.sender ?? "")
        let mirror = AppMuteMirror.load()
        let mutedIn = mirror.accounts.keys.sorted().first { mirror.isMuted(account: $0, jid: chat) }
        content.threadIdentifier = "\(mutedIn ?? "")|\(chat)"
        if mutedIn != nil {
            content.sound = nil
            content.interruptionLevel = .passive
            logger.log("[nse]", .trace, "muted chat: silent notice", ["chat": chat])
        }
        contentHandler(content)
    }

    override func serviceExtensionTimeWillExpire() {
        logger.log("[nse]", .warn, "service extension time will expire")
        logger.flush()
    }

    private static func bareJID(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let slash = trimmed.firstIndex(of: "/") else { return trimmed.lowercased() }
        return String(trimmed[..<slash]).lowercased()
    }
}
