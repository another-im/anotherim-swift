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
///
/// The handler is called on the main thread, the events in the order the
/// system sent them.
final class MacPowerEvents: NSObject {
    enum Event: Sendable {
        case willSleep
        case didWake
        case screenLocked
        case screenUnlocked
    }

    private let handle: @Sendable (Event) -> Void
    private var centers: [NotificationCenter] = []

    /// The notifications heard, by name.
    private static let events: [String: Event] = [
        "NSWorkspaceWillSleepNotification": .willSleep,
        "NSWorkspaceDidWakeNotification": .didWake,
        "com.apple.screenIsLocked": .screenLocked,
        "com.apple.screenIsUnlocked": .screenUnlocked
    ]

    init(_ handle: @escaping @Sendable (Event) -> Void) {
        self.handle = handle
        super.init()
        #if targetEnvironment(macCatalyst)
        if let workspace = Self.center(of: "NSWorkspace", shared: "sharedWorkspace", member: "notificationCenter") {
            observe(workspace, "NSWorkspaceWillSleepNotification")
            observe(workspace, "NSWorkspaceDidWakeNotification")
        }
        if let distributed = Self.center(of: "NSDistributedNotificationCenter", shared: "defaultCenter", member: nil) {
            observe(distributed, "com.apple.screenIsLocked", deliveredAtOnce: true)
            observe(distributed, "com.apple.screenIsUnlocked", deliveredAtOnce: true)
        }
        #endif
    }

    deinit {
        for center in centers {
            center.removeObserver(self)
        }
    }

    /// Hear `name` from `center`. A distributed notification is asked for
    /// at once (`deliveredAtOnce`): by default AppKit holds those back while
    /// the app is not the active one (NSNotificationSuspensionBehaviorCoalesce),
    /// so a screen locked with another app in front would reach us only
    /// when the person next came to the window, together with the unlock
    /// and in either order, and the messages would have stayed open on the
    /// locked screen. The method with the behaviour is AppKit's, called
    /// through its implementation since Catalyst does not declare it.
    private func observe(_ center: NotificationCenter, _ name: String, deliveredAtOnce: Bool = false) {
        let selector = NSSelectorFromString("addObserver:selector:name:object:suspensionBehavior:")
        if deliveredAtOnce, center.responds(to: selector), let implementation = center.method(for: selector) {
            typealias Add = @convention(c) (AnyObject, Selector, AnyObject, Selector, NSString?, AnyObject?, UInt) -> Void
            let add = unsafeBitCast(implementation, to: Add.self)
            // NSNotificationSuspensionBehaviorDeliverImmediately
            add(center, selector, self, #selector(heard(_:)), name as NSString, nil, 4)
        } else {
            center.addObserver(self, selector: #selector(heard(_:)), name: Notification.Name(name), object: nil)
        }
        if !centers.contains(where: { $0 === center }) { centers.append(center) }
    }

    @objc private func heard(_ notification: Notification) {
        guard let event = Self.events[notification.name.rawValue] else { return }
        if Thread.isMainThread {
            handle(event)
        } else {
            let handle = handle
            DispatchQueue.main.async { handle(event) }
        }
    }

    /// `[[class shared] member]`, or `[class shared]` with no member, when
    /// it is a notification center; nil where the class or a method is not
    /// there, since an unknown key would raise.
    private static func center(of className: String, shared: String, member: String?) -> NotificationCenter? {
        guard let type = NSClassFromString(className) as AnyObject?, type.responds(to: NSSelectorFromString(shared)) else { return nil }
        let object = type.value(forKey: shared) as AnyObject?
        guard let member else { return object as? NotificationCenter }
        guard let object, object.responds(to: NSSelectorFromString(member)) else { return nil }
        return object.value(forKey: member) as? NotificationCenter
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
