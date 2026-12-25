import PushKit
import UIKit
import UserNotifications

@MainActor
final class AppDelegate: NSObject, UIApplicationDelegate {
    let env = AppEnvironment.makeDefault()

    private let logger = AppLogger()
    private var voIPPushRegistry: PKPushRegistry?

    func application(_: UIApplication, didFinishLaunchingWithOptions _: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        configureVoIPPushRegistry()
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    func application(_: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken token: Data) {
        logger.log("[push]", .trace, "APNs token received")
        Task {
            await env.registerPushToken(token)
        }
    }

    func application(_: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        logger.log("[push]", .error, "APNs registration failed", error: error)
    }

    /// A background push. Acted on are a read push (apushd sends it as a
    /// silent `background` push with the sealed summary; `apushKind` is read
    /// too should it come in the clear): the chat was read or answered on
    /// another device, so its delivered notices are withdrawn; and a
    /// call-end push, should one come this way rather than through PushKit:
    /// the ring stops. A message from a server without our mod_apush comes
    /// with `content-available` beside its alert: the app connects and tells
    /// who wrote. A wake-up from such a server (a tag, no alert, no
    /// envelope) is all it says of a call or of a room's message, so the
    /// account connects for it as well; our own server's wake-up, which has
    /// no tag, has nothing to fetch and needs nothing here.
    func application(
        _: UIApplication,
        didReceiveRemoteNotification userInfo: [AnyHashable: Any]
    ) async -> UIBackgroundFetchResult {
        let tags = AppPushTags.load()
        let payload = AppPushEnvelope.sealed(in: userInfo, tags: tags).flatMap { try? AppPushEncryption.decryptPayload($0) }
        let tagged = AppPushEnvelope.account(of: userInfo, tags: tags)
        guard AppPushEnvelope.believes(account: payload?.account ?? "", tagged: tagged) else {
            switch AppPushEnvelope.unsealed(userInfo, tags: tags, opened: payload != nil) {
            case .message(let account):
                return await env.handleSenderlessPush(account: account) ? .newData : .noData

            case .wake(let account):
                return await env.handleWakePush(account: account) ? .newData : .noData

            case nil:
                return .noData
            }
        }
        if case .callEnd(let end) = payload {
            logger.log("[push]", .trace, "call-end push", ["id": end.sessionID])
            await env.handleCallEndPush(end)
            if let left = await AppPushCallNotice.withdraw(end) { env.localNotices.missedCallTold(left) }
            return .newData
        }
        guard case .read(let account, let chat) = payload else {
            if userInfo["apushKind"] as? String == "read" {
                logger.log("[push]", .warn, "read push whose envelope names no chat")
            }
            return .noData
        }
        logger.log("[push]", .trace, "read push", ["chat": AppPushThread.bareJID(chat)])
        await AppPushReadWithdrawal.withdraw(account: account, chat: chat)
        return .newData
    }

    private func configureVoIPPushRegistry() {
        guard voIPPushRegistry == nil else { return }

        let registry = PKPushRegistry(queue: .main)
        registry.delegate = self
        registry.desiredPushTypes = [.voIP]
        voIPPushRegistry = registry
        logger.log("[push]", .trace, "PushKit registry configured")
    }
}

extension AppDelegate: @preconcurrency PKPushRegistryDelegate {
    func pushRegistry(_: PKPushRegistry, didUpdate pushCredentials: PKPushCredentials, for type: PKPushType) {
        guard type == .voIP else { return }
        logger.log("[push]", .trace, "VoIP token received")
        Task {
            await env.registerVoIPPushToken(pushCredentials.token)
        }
    }

    func pushRegistry(_: PKPushRegistry, didInvalidatePushTokenFor type: PKPushType) {
        guard type == .voIP else { return }
        logger.log("[push]", .warn, "VoIP token invalidated")
        Task {
            await env.invalidateVoIPPushToken()
        }
    }

    func pushRegistry(
        _: PKPushRegistry,
        didReceiveIncomingPushWith payload: PKPushPayload,
        for type: PKPushType
    ) async {
        guard type == .voIP else { return }
        #if DEBUG
            AppPushDiagnosticsStore.recordVoIPPushReceived()
        #endif
        logger.log("[push]", .trace, "VoIP push received")
        await env.handleIncomingVoIPPush(
            // the public path has no calls: a tagged push is never one
            AppPushEnvelope.sealed(in: payload.dictionaryPayload, tags: AppPushTags())
        )
    }
}

/// A notice while the app is in front (anotherim-js: another chat's message
/// is told with the window in front too, as Gajim and Conversations tell
/// it): shown, unless it is of the chat being looked at (ChatLooking), which
/// libtacky never alerts for and a push of it only repeats.
extension AppDelegate: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(
        _: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping @Sendable (UNNotificationPresentationOptions) -> Void
    ) {
        let thread = notification.request.content.threadIdentifier
        let options: UNNotificationPresentationOptions = notification.request.content.sound == nil ? [.banner, .list] : [.banner, .list, .sound]
        let isCall = notification.request.content.userInfo[AppPushCallNotice.sessionKey] != nil
        // a name put to what a push told of already: into the list, with no banner over what the person is doing
        let isRepeat = notification.request.content.userInfo[AppNoticeFold.repeatKey] as? Bool == true
        Task { @MainActor in
            // in front with the messages open, the session tells of the message by name and rings for the call;
            // behind the lock screen nothing does, and the push's own notice is all there is
            let told = (AppPushThread.isSenderless(thread) || isCall) && env.pinGatePassed && env.isStoreOpen
            if env.chatLooking.isLooking(thread: thread) || told {
                completionHandler([])
            } else {
                completionHandler(isRepeat ? [.list] : options)
            }
        }
    }

    /// a notice tapped on the lock screen, in the list or as a banner opens its chat (NoticeTapPresenter)
    nonisolated func userNotificationCenter(
        _: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping @Sendable () -> Void
    ) {
        let thread = response.notification.request.content.threadIdentifier
        let tapped = response.actionIdentifier == UNNotificationDefaultActionIdentifier
        Task { @MainActor in
            if tapped { env.noticeTaps.receive(thread: thread) }
            completionHandler()
        }
    }
}

/// Takes a chat's delivered notices off the lock screen on a read push, by
/// the thread the notification service extension filed them under
/// (`AppPushThread`), as ChatNotificationWithdrawal does when the chat's
/// read point moves in the app; the chat's count leaves the unread mirror
/// and the icon with them.
enum AppPushReadWithdrawal {
    static func withdraw(account: String, chat: String) async {
        let thread = AppPushThread.identifier(account: account, chat: chat, isPrivate: AppPushThread.isPrivate(chat, isRoom: AppMuteMirror.load().isRoom))
        let center = UNUserNotificationCenter.current()
        var unread = AppUnreadMirror.load()
        if unread.chats[thread] != nil {
            unread.set(thread, 0)
            try? unread.save()
            try? await center.setBadgeCount(unread.total)
        }
        let withdrawn = await center.deliveredNotifications()
            .filter { $0.request.content.threadIdentifier == thread }
            .map(\.request.identifier)
        guard !withdrawn.isEmpty else { return }
        center.removeDeliveredNotifications(withIdentifiers: withdrawn)
    }
}

/// A call's notice goes when the call is over (a call-end push): answered
/// or declined on another device it leaves nothing; given up by the caller
/// it leaves "Missed call" under the caller's name, under the identifier
/// LocalNotices gives a missed call, so the session's own notice of it
/// takes its place.
extension AppPushCallNotice {
    /// The identifier of the "Missed call" it left, nil for none.
    @discardableResult
    static func withdraw(_ end: AppCallEndPush) async -> String? {
        let center = UNUserNotificationCenter.current()
        let delivered = await center.deliveredNotifications()
        let rung = identifiers(of: end.sessionID, in: delivered.map { ($0.request.identifier, $0.request.content.userInfo) })
        guard !rung.isEmpty else { return nil }
        let shown = delivered.first { rung.contains($0.request.identifier) }?.request.content
        center.removeDeliveredNotifications(withIdentifiers: rung)
        guard end.reason == .retracted, let shown else { return nil }
        let content = UNMutableNotificationContent()
        content.title = shown.title
        content.body = String(localized: "Calls.log.missed", defaultValue: "Missed call")
        content.threadIdentifier = shown.threadIdentifier
        content.userInfo = [AppNoticeFold.localKey: true, AppNoticeFold.idsKey: [String]()]
        content.interruptionLevel = .passive
        let identifier = LocalNotice.identifier(missedCall: end.sessionID, thread: shown.threadIdentifier)
        try? await center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: nil))
        return identifier
    }
}
