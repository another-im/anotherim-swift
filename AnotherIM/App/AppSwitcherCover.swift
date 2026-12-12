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
    /// what had the keyboard as the cover went up: the keyboard is over every window, the cover and the lock
    /// screen too, so it is let go here and given back to a field still in front on return
    private static weak var keyHolder: UIResponder?

    /// Up as the app goes to the background; `.active` is `hide()`'s.
    static func update(for phase: ScenePhase, storeOpen: Bool) {
        if phase == .background, storeOpen { show() }
    }

    private static func show() {
        #if !targetEnvironment(macCatalyst)
            guard windows.isEmpty else { return }
            keyHolder = UIResponder.holdingKeys()
            keyHolder?.resignFirstResponder()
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
        if let view = keyHolder as? UIView, isInFront(view) {
            view.becomeFirstResponder()
        }
        keyHolder = nil
    }

    /// in the key window with nothing presented over it: the lock screen or a viewer keeps the keyboard down
    private static func isInFront(_ view: UIView) -> Bool {
        guard let window = view.window, window.isKeyWindow, var top = window.rootViewController else { return false }
        while let presented = top.presentedViewController {
            top = presented
        }
        return view.isDescendant(of: top.view)
    }

    /// The launch storyboard itself, so the switcher shows what a cold
    /// start shows.
    private static func launchScreen() -> UIViewController {
        UIStoryboard(name: "launchscreen", bundle: nil).instantiateInitialViewController() ?? UIViewController()
    }
}

private extension UIResponder {
    private static weak var found: UIResponder?

    /// the first responder, asked for down the responder chain
    static func holdingKeys() -> UIResponder? {
        found = nil
        UIApplication.shared.sendAction(#selector(reportHoldingKeys), to: nil, from: nil, for: nil)
        return found
    }

    @objc
    private func reportHoldingKeys() {
        UIResponder.found = self
    }
}
