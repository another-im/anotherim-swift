import AVKit
import Combine
import SwiftUI
import UIKit

/// The call's screen and its bar in a window of their own over the scene's, so a sheet or a cover the app shows is
/// under them too. The window is never key: a field in the app keeps the keyboard while the call is put aside. It
/// takes a touch only on what it draws (`CallPresentation.takesTouch`), and VoiceOver stays in it while the screen
/// shows. The bar's room is taken from the app as `CallBarRoom` says, laid out as the bar comes and goes; nothing of
/// the call's state reaches the app's views.
struct CallWindowHost: ViewModifier {
    let env: AppEnvironment
    let calls: CallsModel?
    @StateObject private var room = CallWindowRoom()

    func body(content: Content) -> some View {
        let inset = CallBarRoom.appInset(bar: room.bar)
        content
            .safeAreaInset(edge: .top, spacing: 0) {
                if inset > 0 {
                    Color.clear.frame(height: inset)
                }
            }
            .environment(\.callBarShown, inset > 0)
            .background {
                CallWindowAttacher(env: env, calls: calls, room: room)
                    .frame(width: 0, height: 0)
            }
    }
}

extension EnvironmentValues {
    /// the bar of a call put aside is over the window's top, under the Mac's traffic lights
    @Entry var callBarShown = false
}

/// The room a call's bar takes from the app. On a phone and an iPad the app's window moves down by the bar's part
/// below the status area and is shorter by as much, its bottom where it was, so whatever it presents (a sheet, a
/// cover, an alert) moves with it. UIKit gives the view controllers in the moved window the same top inset as in one
/// over the whole scene, so their content starts under the bar and what runs into the status area lies under the
/// green. On the Mac the window is left where it is and the bar's height is a top inset of the app's content, under
/// the title bar.
enum CallBarRoom {
    #if targetEnvironment(macCatalyst)
        static let movesWindow = false
    #else
        static let movesWindow = true
    #endif

    /// the app's window in the scene's coordinates, `scene` the frame of a window over the whole scene, `bar` the
    /// bar's in it and `statusArea` that window's top safe area
    static func appWindow(scene: CGRect, bar: CGRect?, statusArea: CGFloat, movesWindow: Bool = movesWindow) -> CGRect {
        guard movesWindow, let bar, !bar.isEmpty else { return scene }
        let shift = min(max(bar.maxY - statusArea, 0), scene.height)
        return CGRect(x: scene.minX, y: scene.minY + shift, width: scene.width, height: scene.height - shift)
    }

    static func appInset(bar: CGRect?, movesWindow: Bool = movesWindow) -> CGFloat {
        movesWindow ? 0 : bar?.height ?? 0
    }
}

/// What the call's window draws while the call is put aside, in the window's coordinates, by view.
@MainActor
final class CallWindowRoom: ObservableObject {
    enum Drawn {
        case bar
    }

    @Published private(set) var bar: CGRect?
    private(set) var drawn: [Drawn: CGRect] = [:]

    func place(_ view: Drawn, _ frame: CGRect?) {
        drawn[view] = frame
        if bar != drawn[.bar] {
            bar = drawn[.bar]
        }
    }
}

/// Hands the scene of the app's window to a `CallWindow` and takes it down with the scene.
private struct CallWindowAttacher: UIViewRepresentable {
    let env: AppEnvironment
    let calls: CallsModel?
    let room: CallWindowRoom

    func makeUIView(context _: Context) -> ProbeView {
        ProbeView(env: env, room: room)
    }

    func updateUIView(_ view: ProbeView, context _: Context) {
        view.calls = calls
    }

    final class ProbeView: UIView {
        private let env: AppEnvironment
        private let room: CallWindowRoom
        private var callWindow: CallWindow?

        var calls: CallsModel? {
            didSet {
                if calls !== oldValue { attach() }
            }
        }

        init(env: AppEnvironment, room: CallWindowRoom) {
            self.env = env
            self.room = room
            super.init(frame: .zero)
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(sceneDisconnected),
                name: UIScene.didDisconnectNotification,
                object: nil
            )
        }

        required init?(coder _: NSCoder) {
            nil
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            attach()
        }

        @objc
        private func sceneDisconnected(_ notification: Notification) {
            guard let callWindow, notification.object as? UIWindowScene === callWindow.windowScene else { return }
            detach()
        }

        private func attach() {
            let scene = window?.windowScene
            if let callWindow, callWindow.windowScene !== scene || callWindow.calls !== calls {
                detach()
            }
            guard callWindow == nil, let scene, let calls else { return }
            callWindow = CallWindow(scene: scene, below: window, calls: calls, env: env, room: room)
        }

        private func detach() {
            callWindow?.close()
            callWindow = nil
        }
    }
}

/// The window over the scene's: hidden while there is no call to show, never key.
final class CallWindow: UIWindow {
    let calls: CallsModel
    private let room: CallWindowRoom
    private let host: CallLayerHost
    private var shows = CallPresentation.Layer.none
    private var watch: AnyCancellable?
    private var barWatch: AnyCancellable?
    private var appMoved = false
    #if !targetEnvironment(macCatalyst)
        private var systemPiP: CallSystemPiP?
    #endif

    init(scene: UIWindowScene, below: UIWindow?, calls: CallsModel, env: AppEnvironment, room: CallWindowRoom) {
        self.calls = calls
        self.room = room
        host = CallLayerHost(rootView: CallLayer(env: env, calls: calls, room: room))
        host.below = below
        host.view.backgroundColor = .clear
        super.init(windowScene: scene)
        windowLevel = .normal + 1
        rootViewController = host
        isHidden = true
        watch = calls.$activeCall.combineLatest(calls.$isMinimised)
            .map { CallPresentation.layer($0, minimised: $1) }
            .removeDuplicates()
            .sink { [weak self] in self?.show($0) }
        if CallBarRoom.movesWindow {
            barWatch = room.$bar.sink { [weak self] in self?.placeApp(under: $0) }
        }
        #if !targetEnvironment(macCatalyst)
            if CallPresentation.usesSystemPiP, AVPictureInPictureController.isPictureInPictureSupported() {
                systemPiP = CallSystemPiP(window: self, calls: calls, avatars: env.avatars)
            }
        #endif
    }

    required init?(coder _: NSCoder) {
        nil
    }

    override var canBecomeKey: Bool {
        false
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard CallPresentation.takesTouch(at: point, layer: shows, drawn: room.drawn.values) else { return nil }
        return super.hitTest(point, with: event)
    }

    /// the scene resized or turned this window, the app's with it: the app's goes back under the bar
    override func layoutSubviews() {
        super.layoutSubviews()
        if CallBarRoom.movesWindow {
            placeApp(under: room.bar)
        }
    }

    func close() {
        watch = nil
        #if !targetEnvironment(macCatalyst)
            systemPiP?.close()
            systemPiP = nil
        #endif
        show(.none)
        barWatch = nil
        windowScene = nil
    }

    /// the app's window below the bar, and over the whole scene again once the bar is gone; touched only while the
    /// bar is there and once as it goes
    private func placeApp(under bar: CGRect?) {
        guard let app = host.below, bar != nil || appMoved else { return }
        let placed = CallBarRoom.appWindow(scene: frame, bar: bar, statusArea: host.view.safeAreaInsets.top)
        appMoved = bar != nil
        if app.frame != placed {
            app.frame = placed
        }
    }

    private func show(_ layer: CallPresentation.Layer) {
        let modal = layer == .screen
        let wasModal = shows == .screen
        shows = layer
        if layer != .bar {
            room.place(.bar, nil)
        }
        isHidden = layer == .none
        accessibilityViewIsModal = modal
        host.shows = layer
        host.setNeedsStatusBarAppearanceUpdate()
        if modal != wasModal {
            // the modal flag is not known to hide another window, so the app's is hidden too
            host.below?.accessibilityElementsHidden = modal
            UIAccessibility.post(notification: .screenChanged, argument: nil)
        }
    }
}

/// Over the bar the status bar is light on the green, shown or hidden as the app has it; the screen's own over it.
private final class CallLayerHost: UIHostingController<CallLayer> {
    weak var below: UIWindow?
    var shows = CallPresentation.Layer.none

    override var preferredStatusBarStyle: UIStatusBarStyle {
        shows == .bar ? .lightContent : .default
    }

    override var childForStatusBarHidden: UIViewController? {
        shows == .screen ? nil : front
    }

    /// the app's controller that has the status bar: the root, or the last one shown over it that takes it
    private var front: UIViewController? {
        var front = below?.rootViewController
        var next = front?.presentedViewController
        while let shown = next {
            if shown.modalPresentationStyle == .fullScreen || shown.modalPresentationCapturesStatusBarAppearance {
                front = shown
            }
            next = shown.presentedViewController
        }
        return front
    }
}

/// The window's content: the bar, the screen over it, both with what the app's window has around it.
struct CallLayer: View {
    let env: AppEnvironment
    let calls: CallsModel
    let room: CallWindowRoom

    var body: some View {
        ZStack(alignment: .top) {
            CallMinimisedBar(calls: calls, room: room)
            CallOverlay(calls: calls, avatars: env.avatars)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea(.keyboard)
        .modifier(AppLook(env: env))
    }
}
