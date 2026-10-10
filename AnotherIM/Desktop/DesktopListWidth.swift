import CoreGraphics
import Foundation

/// The chat list's width on a desk, anotherim-js's pane divider
/// (pane-divider.ts): 320px to start with (theme.css `--list-width`), never
/// under 220px -- more when the window buttons take more than the 78px the
/// web set that with (`minListWidth`) -- and never over half the window
/// (AppShell.qml's share). The width the user dragged to is kept per device
/// (the web keeps it per browser, localStorage `anotherim.listWidth`): it is
/// about this screen. A narrower window pulls it back without forgetting it.
enum DesktopListWidth {
    static let defaultsKey = "anotherim.listWidth"
    /// theme.css `--list-width`.
    static let standard = SharedStyle.Platform.web(320)
    /// pane-divider.ts `MIN_LIST`.
    static let minimum = SharedStyle.Platform.web(220)
    /// pane-divider.ts `MAX_SHARE`.
    static let maxShare: CGFloat = 0.5
    /// window-frame.ts `TRAFFIC_LIGHTS_INSET`, the room `minimum` was set with.
    static let windowButtonsRoom = SharedStyle.Platform.web(78)
    /// What an arrow key moves the divider by (pane-divider.ts `#key`).
    static let keyStep = SharedStyle.Platform.web(16)

    /// The narrowest list whose header still fits beside the window
    /// buttons: wider by as much as they take more than `windowButtonsRoom`.
    static func minimum(windowButtons: CGFloat) -> CGFloat {
        minimum + max(0, windowButtons.rounded(.up) - windowButtonsRoom)
    }

    /// `width` kept within `minimum` and half the window, in whole points.
    /// A window not measured yet (0) sets no upper bound.
    static func clamp(_ width: CGFloat, window: CGFloat, minimum: CGFloat = minimum) -> CGFloat {
        let upper = window > 0 ? window * maxShare : .infinity
        return max(minimum, min(width, upper)).rounded()
    }

    /// The width last dragged to, or `standard` when none was.
    static func remembered(_ defaults: UserDefaults = .standard) -> CGFloat {
        let value = defaults.double(forKey: defaultsKey)
        return value.isFinite && value > 0 ? CGFloat(value) : standard
    }

    static func remember(_ width: CGFloat, in defaults: UserDefaults = .standard) {
        defaults.set(Double(width), forKey: defaultsKey)
    }

    /// One drag of the divider. At a limit it starts over from where the
    /// pointer is, so turning back moves the line at once rather than only
    /// once the pointer is back over it (pane-divider.ts `#move`: "it is
    /// impossible to restore it from 1st try").
    struct Drag: Equatable {
        private(set) var startWidth: CGFloat
        private(set) var startTranslation: CGFloat = 0

        init(startWidth: CGFloat) {
            self.startWidth = startWidth
        }

        /// The width for the pointer `translation` from where the drag began.
        mutating func width(at translation: CGFloat, window: CGFloat, minimum: CGFloat) -> CGFloat {
            let wanted = startWidth + translation - startTranslation
            let width = DesktopListWidth.clamp(wanted, window: window, minimum: minimum)
            if abs(width - wanted) >= 1 {
                startWidth = width
                startTranslation = translation
            }
            return width
        }
    }
}
