import AppKit
import Foundation
import UserNotifications

/// CallKit's reasons, which the Mac has no CallKit to give; `CallsModel`
/// passes them to `CallKitController` on both platforms.
enum CXCallEndedReason {
    case failed
    case remoteEnded
    case unanswered
    case answeredElsewhere
    case declinedElsewhere
}

// ponytail: no ringtone of our own and no time-sensitive interruption (needs an
// entitlement); add them if a banner with the default sound is missed too often.

/// The Mac's stand-in for CallKit, under the same name and calls, so
/// `CallsModel` is one model on both platforms. Nothing here owns the call:
/// what the model asks of "the system" (start, answer, end) is performed at
/// once, and an incoming call rings as a notification with Accept and
/// Decline while the app is not frontmost (the in-app call screen shows it
/// otherwise). The audio needs no session: WebRTC's device module opens
/// Core Audio itself.
final class CallKitController: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    enum ActionKind: Hashable {
        case start
        case answer
        case end
        case mute
    }

    enum Event {
        /// `(kind, callKitID, actionID)`.
        case action(ActionKind, UUID, UUID)
        case mute(UUID, UUID, Bool)
        case transactionFailed(ActionKind, UUID, String)
        case actionTimedOut(ActionKind, UUID)
        case audioSession(Bool)
        case reset
    }

    private static let category = "im.narayana.anotherim.call.incoming"
    private static let accept = "im.narayana.anotherim.call.accept"
    private static let decline = "im.narayana.anotherim.call.decline"

    private let continuation: AsyncStream<Event>.Continuation
    let events: AsyncStream<Event>

    override init() {
        let stream = AsyncStream.makeStream(of: Event.self, bufferingPolicy: .unbounded)
        events = stream.stream
        continuation = stream.continuation
        super.init()
        let center = UNUserNotificationCenter.current()
        center.setNotificationCategories([
            UNNotificationCategory(
                identifier: Self.category,
                actions: [
                    UNNotificationAction(identifier: Self.accept, title: String(localized: .callActionAnswer), options: [.foreground]),
                    UNNotificationAction(identifier: Self.decline, title: String(localized: .callActionDecline), options: [.destructive])
                ],
                intentIdentifiers: []
            )
        ])
        // Permission is asked once the chats show (`AppEnvironment.requestNotificationAuthorization`).
        center.delegate = self
    }

    // MARK: - Requests

    func requestStart(_ call: ActiveCall) {
        perform(.start, call.callKitID)
    }

    func requestAnswer(_ call: ActiveCall) {
        removeNotification(call.callKitID)
        perform(.answer, call.callKitID)
    }

    func requestEnd(_ call: ActiveCall) {
        requestEnd(callID: call.callKitID)
    }

    func requestEnd(callID: UUID) {
        removeNotification(callID)
        perform(.end, callID)
    }

    /// The model has muted the track already; there is no system screen to tell.
    func requestMute(_: ActiveCall, muted _: Bool) {}

    // MARK: - Reports

    func reportIncoming(_ call: ActiveCall) async throws {
        try await reportIncoming(callID: call.callKitID, name: call.name, video: call.isVideo)
    }

    func reportIncoming(callID: UUID, name: String, video: Bool) async throws {
        guard await !MainActor.run(body: { NSApp.isActive }) else { return }
        let content = UNMutableNotificationContent()
        content.title = name
        content.body = video
            ? "\(String(localized: .callStatusIncoming)) · \(String(localized: .callActionVideo))"
            : String(localized: .callStatusIncoming)
        content.sound = .default
        content.categoryIdentifier = Self.category
        try await UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: callID.uuidString, content: content, trigger: nil)
        )
    }

    func updateIncoming(_: ActiveCall) {}

    func reportConnected(_: ActiveCall) {}

    func reportEnded(_ call: ActiveCall, reason _: CXCallEndedReason) {
        removeNotification(call.callKitID)
    }

    func reportEnded(callID: UUID, reason _: CXCallEndedReason) {
        removeNotification(callID)
    }

    func complete(_: UUID, success _: Bool) {}

    // MARK: - UNUserNotificationCenterDelegate

    func userNotificationCenter(
        _: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        defer { completionHandler() }
        let request = response.notification.request
        guard request.content.categoryIdentifier == Self.category, let callID = UUID(uuidString: request.identifier) else { return }
        switch response.actionIdentifier {
        case Self.accept:
            perform(.answer, callID)

        case Self.decline:
            perform(.end, callID)

        default:
            // The banner itself: the app comes forward and its call screen rings on.
            break
        }
    }

    // MARK: - Internals

    private func perform(_ kind: ActionKind, _ callID: UUID) {
        continuation.yield(.action(kind, callID, UUID()))
    }

    private func removeNotification(_ callID: UUID) {
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [callID.uuidString])
    }
}
