import SwiftUI
import UIKit

/// The window's frame on the Mac (Mac Catalyst), as anotherim-js draws its
/// desktop window: no grey title bar of its own, the page reaching the
/// window's top, and the traffic lights over the app's own top corner --
/// the rail's, in the wide window (`MainScreen`), which leaves them room.
///
/// Only the title and the toolbar are hidden here; the buttons stay where
/// macOS puts them. experimental/catalyst moved them through AppKit and
/// padded the list's bar by where they ended up, and that padding fed the
/// bar's own position until the app spun at 100% CPU (472d2f1). The room
/// they get now is the window's top safe area, which only the window sets
/// (macOS's title bar height; none in full screen, where the buttons go),
/// and no bar's layout reads it back.
enum MacWindowChrome {
    /// The scene's title bar made invisible; once per scene is enough,
    /// again is harmless.
    @MainActor
    static func attach(to scene: UIWindowScene) {
        #if targetEnvironment(macCatalyst)
            guard let titlebar = scene.titlebar else { return }
            if titlebar.titleVisibility != .hidden {
                titlebar.titleVisibility = .hidden
            }
            if titlebar.toolbar != nil {
                titlebar.toolbar = nil
            }
        #endif
    }

    /// Whether the page runs under the hidden title bar (the Mac).
    static var drawsUnderTitlebar: Bool {
        #if targetEnvironment(macCatalyst)
            true
        #else
            false
        #endif
    }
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
            MacWindowChrome.attach(to: scene)
        }
    }
}

/// The Mac idiom (project.yml's "Optimized for Mac") draws SwiftUI's
/// controls as AppKit's: a Toggle as a checkbox, a Button with no style of
/// its own as a bezelled push button. The screens were drawn for the iPad's,
/// so a style left unsaid is the iPad's here: switches, and buttons as their
/// tinted labels. A screen that names a style keeps it.
struct MacIdiomControls: ViewModifier {
    func body(content: Content) -> some View {
        #if targetEnvironment(macCatalyst)
            content
                .toggleStyle(.switch)
                .buttonStyle(.borderless)
        #else
            content
        #endif
    }
}
