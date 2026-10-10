import SwiftUI

/// Which of the app's two layouts is on screen, picked by MainScreen from
/// the device and the window (the user, 2026-10-10: "even on iPad (in
/// horizontal mode) to use this desktop layout (but in vertical mode -
/// mobile, phone layout)"). The views only one layout draws live in
/// `AnotherIM/Desktop` and `AnotherIM/Mobile`; `Screens` is what both share,
/// and a shared view that differs between them reads this from the
/// environment and hands over to the layout's own piece.
enum AppLayout: Equatable, Sendable {
    /// The phone's tabs, every screen pushed (AnotherIM/Mobile).
    case mobile
    /// anotherim-js's app shell: the chat list in a column and the open chat beside it (AnotherIM/Desktop).
    case desktop

    enum Device: Equatable, Sendable {
        case phone
        case pad
        case mac

        @MainActor static var current: Device {
            #if targetEnvironment(macCatalyst)
                return .mac
            #else
                return UIDevice.current.userInterfaceIdiom == .pad ? .pad : .phone
            #endif
        }
    }

    /// anotherim-js's breakpoint (app-shell.ts, `max-width: 720px`).
    static let desktopMinWidth: CGFloat = 720

    /// A phone is always mobile; an iPad is a desk held sideways (in Split
    /// View, while its share is wide enough); a Mac window is one while it
    /// is wide enough.
    static func resolve(device: Device, size: CGSize) -> AppLayout {
        switch device {
        case .phone:
            return .mobile

        case .pad:
            return size.width > size.height && size.width >= desktopMinWidth ? .desktop : .mobile

        case .mac:
            return size.width >= desktopMinWidth ? .desktop : .mobile
        }
    }

    /// The chat's OMEMO padlock: in the composer on a phone, in the header on a desk (DesktopChatHeader).
    var padlockInComposer: Bool {
        self == .mobile
    }
}

private struct AppLayoutKey: EnvironmentKey {
    static let defaultValue = AppLayout.mobile
}

extension EnvironmentValues {
    var appLayout: AppLayout {
        get { self[AppLayoutKey.self] }
        set { self[AppLayoutKey.self] = newValue }
    }
}
