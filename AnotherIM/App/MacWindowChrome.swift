import SwiftUI
import UIKit

/// The window's own controls on the Mac (Mac Catalyst), as anotherim-js
/// has them under its overlay title bar: no title bar of its own, the page
/// reaching the window's top, and the traffic lights floating over the
/// leftmost header bar, centred in its `SharedStyle.TopBar.height` row
/// (the user, 2026-10-10, with the web client's screenshot: "how the
/// anotherim-swift should look on the Mac").
///
/// Catalyst hides the title bar through `UITitlebar` but has no API for
/// the buttons' place, so they are moved in AppKit through the Objective-C
/// runtime, as the web shell's `window_frame.rs` does: the title bar
/// container made the header's height, the buttons centred in it, again
/// whenever macOS may have laid it out afresh (resize, key, full screen).
/// `leadingInset` is the room a header bar at the window's top left leaves
/// them (`SharedTopBar`); 0 in full screen, where macOS hides them, and
/// everywhere but the Mac.
@MainActor
final class MacWindowChrome: ObservableObject {
    static let shared = MacWindowChrome()

    /// From the window's left edge to the end of the zoom button plus air.
    @Published private(set) var leadingInset: CGFloat = 0
    /// How far down from the window's top the buttons' row reaches, in
    /// this app's points; `leadingInset` is in them too. AppKit's are
    /// `SharedStyle.Platform.scale` of these (Catalyst draws the app at 77%).
    let rowHeight: CGFloat = SharedStyle.TopBar.height

    #if targetEnvironment(macCatalyst)
        private static let closeX: CGFloat = 16
        private static let air: CGFloat = 14
        private static let fullScreenMask: UInt = 1 << 14
        private var observers: [NSObjectProtocol] = []
        private var attachedScenes: Set<ObjectIdentifier> = []
    #endif

    private init() {}

    /// The window scene's title bar hidden and the buttons placed; once per scene.
    func attach(to scene: UIWindowScene) {
        #if targetEnvironment(macCatalyst)
            guard attachedScenes.insert(ObjectIdentifier(scene)).inserted else { return }
            if let titlebar = scene.titlebar {
                titlebar.titleVisibility = .hidden
                titlebar.toolbar = nil
            }
            if observers.isEmpty {
                let names = [
                    "NSWindowDidResizeNotification",
                    "NSWindowDidEndLiveResizeNotification",
                    "NSWindowDidBecomeKeyNotification",
                    "NSWindowDidResignKeyNotification",
                    "NSWindowDidEnterFullScreenNotification",
                    "NSWindowDidExitFullScreenNotification",
                    "NSWindowDidChangeBackingPropertiesNotification"
                ]
                observers = names.map { name in
                    NotificationCenter.default.addObserver(forName: Notification.Name(name), object: nil, queue: .main) { _ in
                        MainActor.assumeIsolated {
                            MacWindowChrome.shared.placeSoon()
                        }
                    }
                }
            }
            placeSoon()
        #endif
    }

    #if targetEnvironment(macCatalyst)
        /// After the current pass: AppKit lays the title bar out after the
        /// notification, and would put the buttons back.
        private func placeSoon() {
            DispatchQueue.main.async {
                MacWindowChrome.shared.placeAll()
            }
        }

        private func placeAll() {
            Self.dropTitlebarInset()
            guard let windows = Self.appKitWindows() else { return }
            var inset: CGFloat?
            for window in windows {
                if let placed = Self.place(in: window) {
                    inset = max(inset ?? 0, placed)
                }
            }
            if let inset, inset / SharedStyle.Platform.scale != leadingInset {
                leadingInset = inset / SharedStyle.Platform.scale
            }
        }

        /// Catalyst keeps the hidden title bar's height as the window's top
        /// safe area, which put every header that far under the buttons'
        /// row (the user, 2026-10-10: "too much space from top"). The root
        /// controller takes it back, so the page starts at the window's top.
        private static func dropTitlebarInset() {
            for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
                for window in scene.windows {
                    guard let root = window.rootViewController else { continue }
                    let top = -window.safeAreaInsets.top
                    if root.additionalSafeAreaInsets.top != top {
                        root.additionalSafeAreaInsets.top = top
                    }
                }
            }
        }

        /// `NSApplication.sharedApplication.windows`.
        private static func appKitWindows() -> [NSObject]? {
            guard let appClass = NSClassFromString("NSApplication") as? NSObject.Type,
                  let app = appClass.value(forKey: "sharedApplication") as? NSObject
            else { return nil }
            return app.value(forKey: "windows") as? [NSObject]
        }

        /// Moves one window's buttons; the inset its header bar leaves them,
        /// 0 in full screen, nil for a window with no buttons (a panel).
        private static func place(in window: NSObject) -> CGFloat? {
            let buttons = [0, 1, 2].compactMap { standardButton($0, of: window) }
            guard let close = buttons.first else { return nil }
            if let mask = (window.value(forKey: "styleMask") as? NSNumber)?.uintValue, mask & fullScreenMask != 0 {
                return 0
            }
            guard let bar = close.value(forKey: "superview") as? NSObject,
                  let container = bar.value(forKey: "superview") as? NSObject,
                  let windowFrame = frame(of: window)
            else { return nil }
            let height = MacWindowChrome.shared.rowHeight * SharedStyle.Platform.scale

            // The container is in the window's non-flipped theme frame: its
            // origin at the bottom, so the top is the window's height less its own.
            if var rect = frame(of: container) {
                rect.size.height = height
                rect.origin.y = windowFrame.height - height
                setFrame(rect, of: container)
            }
            if var rect = frame(of: bar) {
                rect.origin.y = 0
                rect.size.height = height
                setFrame(rect, of: bar)
            }

            let frames = buttons.compactMap { frame(of: $0) }
            guard frames.count == buttons.count else { return nil }
            let spacing = frames.count > 1 ? frames[1].minX - frames[0].minX : 0
            var end: CGFloat = 0
            for (index, button) in buttons.enumerated() {
                var rect = frames[index]
                rect.origin.x = closeX + CGFloat(index) * spacing
                rect.origin.y = max(0, (height - rect.height) / 2)
                setFrame(rect, of: button)
                end = rect.maxX
            }
            return end + air
        }

        /// `-[NSWindow standardWindowButton:]` (0 close, 1 miniaturize, 2 zoom).
        private static func standardButton(_ kind: Int, of window: NSObject) -> NSObject? {
            let selector = NSSelectorFromString("standardWindowButton:")
            guard window.responds(to: selector) else { return nil }
            typealias Getter = @convention(c) (AnyObject, Selector, Int) -> Unmanaged<AnyObject>?
            let getter = unsafeBitCast(window.method(for: selector), to: Getter.self)
            return getter(window, selector, kind)?.takeUnretainedValue() as? NSObject
        }

        private static func frame(of view: NSObject) -> CGRect? {
            (view.value(forKey: "frame") as? NSValue)?.cgRectValue
        }

        private static func setFrame(_ rect: CGRect, of view: NSObject) {
            view.setValue(NSValue(cgRect: rect), forKey: "frame")
        }
    #endif
}

/// Hands the hosting window's scene to `MacWindowChrome` once the view is in a window.
struct MacWindowChromeAttacher: UIViewRepresentable {
    func makeUIView(context _: Context) -> ProbeView {
        ProbeView()
    }

    func updateUIView(_: ProbeView, context _: Context) {}

    final class ProbeView: UIView {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard let scene = window?.windowScene else { return }
            MacWindowChrome.shared.attach(to: scene)
        }
    }
}
