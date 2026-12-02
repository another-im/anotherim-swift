import Foundation

/// Where the app stands between its uses, and what each turn asks for, in order. Nothing here talks to
/// the backend: `AppEnvironment.perform` takes the steps one after another, each with its own checks
/// (an open store, a live call, a PIN passed).
///
/// On iOS a turn is the scene's phase. On the Mac the window stays `active` with the lid shut, so the
/// sleep, the wake and the screen lock come as their own events (`MacPowerEvents`), and a hidden
/// window is only not on screen: the lock and the sleep are the Mac's away.
struct AppLifecycle {
    enum Event: Equatable {
        /// iOS: the scene active or in the background.
        case active, background
        /// The Mac's window shown or hidden (its scene phase).
        case windowShown, windowHidden
        case screenLocked, screenUnlocked, willSleep, didWake
    }

    enum Step: Equatable {
        /// The app in use or not, for the calls too.
        case foreground(Bool)
        /// The auto-lock counts from the first way away.
        case startAutolockCount
        /// The messages close after `awayCloseDelay` in the background.
        case scheduleAwayClose
        /// A store only a wake opened is locked again.
        case relockAfterWake
        /// Not on screen, and idle since now.
        case leaveScreen
        /// Not on screen, still not idle (a hidden Mac window).
        case notOnScreen
        /// The sockets drop, a live call's account aside.
        case suspend
        /// The messages close now (`closeMainWhileAway`).
        case closeMain
        /// Back: the auto-lock checked (on screen), the messages reopened, online again.
        case comeBack(onScreen: Bool)
        /// The accounts resume and look at the network afresh.
        case bringAccountsUp
        case networkChanged
    }

    private(set) var isForeground = false
    private(set) var mac = MacPowerState()

    mutating func step(_ event: Event) -> [Step] {
        switch event {
        case .active:
            return comeBack(onScreen: true)

        case .background:
            isForeground = false
            return [.foreground(false), .startAutolockCount, .scheduleAwayClose, .relockAfterWake, .leaveScreen, .suspend]

        case .windowShown:
            mac.windowHidden = false
            // a window can come forward while the screen is locked or the Mac asleep; the unlock or
            // the wake brings the app back then
            return mac.isAtTheMac ? comeBack(onScreen: true) : []

        case .windowHidden:
            mac.windowHidden = true
            return [.startAutolockCount, .notOnScreen]

        case .screenLocked:
            guard !mac.screenLocked else { return [] }
            mac.screenLocked = true
            guard !mac.asleep else { return [] }
            return [.startAutolockCount, .leaveScreen, .closeMain]

        case .willSleep:
            guard !mac.asleep else { return [] }
            mac.asleep = true
            isForeground = false
            let leave: [Step] = mac.screenLocked ? [] : [.leaveScreen]
            return [.foreground(false), .startAutolockCount] + leave + [.suspend, .closeMain]

        case .didWake:
            guard mac.asleep else { return [] }
            mac.asleep = false
            if mac.screenLocked {
                isForeground = true
                return [.foreground(true), .bringAccountsUp]
            }
            return comeBack(onScreen: !mac.windowHidden) + [.networkChanged]

        case .screenUnlocked:
            guard mac.screenLocked else { return [] }
            mac.screenLocked = false
            return mac.asleep ? [] : comeBack(onScreen: !mac.windowHidden)
        }
    }

    private mutating func comeBack(onScreen: Bool) -> [Step] {
        isForeground = true
        return [.foreground(true), .comeBack(onScreen: onScreen)]
    }
}
