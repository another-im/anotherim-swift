import SwiftUI
import UIKit

/// What the app switcher shows of an open app: the launch screen, not the
/// last chat. iOS takes the switcher's picture once the app is in the
/// background, so the cover goes up at `.background` and comes off at
/// `.active` once the auto-lock has had its say
/// (`AppEnvironment.handleScenePhase`), so an app away past its delay
/// shows the lock screen and not, for a moment, the chat. Not at
/// `.inactive`: Photos' "Add to Photos" question, the Files picker of
/// "Save to Files" and Face ID's sheet all send the app inactive while it
/// is still in front, and the cover hid the very thing being asked.
///
/// It is a window of its own over each of the app's scenes, so a sheet or
/// a full-screen cover the app is showing is under it too. Only while the
/// store is open: the lock screen hides nothing. The Mac has no switcher
/// pictures, and a window there goes inactive whenever another app is in
/// front, so it draws no cover.
@MainActor
enum AppSwitcherCover {
    private static var windows: [UIWindow] = []

    /// Up as the app goes to the background; `.active` is `hide()`'s.
    static func update(for phase: ScenePhase, storeOpen: Bool) {
        if phase == .background, storeOpen { show() }
    }

    private static func show() {
        #if !targetEnvironment(macCatalyst)
            guard windows.isEmpty else { return }
            for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
                let window = UIWindow(windowScene: scene)
                window.windowLevel = .alert + 1
                window.rootViewController = launchScreen()
                window.isHidden = false
                windows.append(window)
            }
        #endif
    }

    static func hide() {
        for window in windows {
            window.isHidden = true
        }
        windows.removeAll()
    }

    /// The launch storyboard itself, so the switcher shows what a cold
    /// start shows.
    private static func launchScreen() -> UIViewController {
        UIStoryboard(name: "launchscreen", bundle: nil).instantiateInitialViewController() ?? UIViewController()
    }
}
