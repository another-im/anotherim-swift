import AppKit
import UserNotifications

/// A message's notice on the Mac while the app is not in front (the backend
/// decides what deserves one: `notify <Notify>`). One per chat, a newer one
/// replacing it, filed under the chat's thread so `ChatNotificationWithdrawal`
/// takes it off when the chat is read. A message sent quietly comes without
/// a sound. A click brings the app forward.
enum MessageNotices {
    @MainActor
    static func post(thread: String, title: String, body: String, silent: Bool) {
        guard !NSApp.isActive else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.threadIdentifier = thread
        if silent {
            content.interruptionLevel = .passive
        } else {
            content.sound = .default
        }
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: thread, content: content, trigger: nil))
    }
}
