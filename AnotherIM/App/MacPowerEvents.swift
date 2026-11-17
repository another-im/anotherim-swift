import Foundation

/// The Mac's sleep, wake and screen lock, which a Catalyst app's scene phase
/// does not show: the window stays `active` while the lid is shut. AppKit
/// says them, NSWorkspace's own notification center the sleep and the wake,
/// the distributed one the screen's lock; neither is in Catalyst's API, but
/// AppKit is loaded in the process, so both are found by name at run time.
/// On iPhone and iPad it hears nothing.
///
/// `willSleep` comes shortly before the sleep and the system does not wait
/// for the app, so what the handler sends then is a best effort; the
/// backend's clock-jump check (liveness.tcl) still finds the dead socket
/// after the wake if nothing else did.
final class MacPowerEvents {
    enum Event: Sendable {
        case willSleep
        case didWake
        case screenLocked
        case screenUnlocked
    }

    private var observers: [(NotificationCenter, NSObjectProtocol)] = []

    init(_ handle: @escaping @Sendable (Event) -> Void) {
        #if targetEnvironment(macCatalyst)
        if let workspace = Self.center(of: "NSWorkspace", shared: "sharedWorkspace", member: "notificationCenter") {
            observe(workspace, "NSWorkspaceWillSleepNotification", .willSleep, handle)
            observe(workspace, "NSWorkspaceDidWakeNotification", .didWake, handle)
        }
        if let distributed = Self.center(of: "NSDistributedNotificationCenter", shared: "defaultCenter", member: nil) {
            observe(distributed, "com.apple.screenIsLocked", .screenLocked, handle)
            observe(distributed, "com.apple.screenIsUnlocked", .screenUnlocked, handle)
        }
        #endif
    }

    deinit {
        for (center, observer) in observers {
            center.removeObserver(observer)
        }
    }

    private func observe(_ center: NotificationCenter, _ name: String, _ event: Event, _ handle: @escaping @Sendable (Event) -> Void) {
        let observer = center.addObserver(forName: Notification.Name(name), object: nil, queue: .main) { _ in
            handle(event)
        }
        observers.append((center, observer))
    }

    /// `[[class shared] member]`, or `[class shared]` with no member, when
    /// it is a notification center.
    private static func center(of className: String, shared: String, member: String?) -> NotificationCenter? {
        guard let type = NSClassFromString(className) else { return nil }
        let object = (type as AnyObject).value(forKey: shared) as AnyObject?
        guard let member else { return object as? NotificationCenter }
        return object?.value(forKey: member) as? NotificationCenter
    }
}

/// Where the Mac stands for `AppEnvironment`'s lifecycle: locked, asleep,
/// the app's window hidden.
struct MacPowerState {
    var screenLocked = false
    var asleep = false
    var windowHidden = false

    /// Awake and unlocked: the person can be at the app.
    var isAtTheMac: Bool { !screenLocked && !asleep }
}
