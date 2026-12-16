import AVKit
import Combine
import SwiftUI
import UIKit

/// The call's screen and its bar in a window of their own over the scene's, so a sheet or a cover the app shows is
/// under them too. The window is never key: a field in the app keeps the keyboard while the call is put aside. It
/// takes a touch only on what it draws (`CallPresentation.takesTouch`), and VoiceOver stays in it while the screen
/// shows. The app keeps the bar's room as a top inset, laid out as the bar comes and goes; nothing of the call's state
/// reaches the app's views.
struct CallWindowHost: ViewModifier {
    let env: AppEnvironment
    let calls: CallsModel?
    @StateObject private var room = CallWindowRoom()

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .top, spacing: 0) {
                if room.barHeight > 0 {
                    Color.clear.frame(height: room.barHeight)
                }
            }
            .environment(\.callBarShown, room.barHeight > 0)
            .background {
                CallWindowAttacher(env: env, calls: calls, room: room)
                    .frame(width: 0, height: 0)
            }
    }
}

extension EnvironmentValues {
    /// the bar of a call put aside is over the window's top, under the Mac's traffic lights too
    @Entry var callBarShown = false
}

/// What the call's window draws while the call is put aside, in the window's coordinates, by view; the bar's height
/// is the app's inset.
@MainActor
final class CallWindowRoom: ObservableObject {
    enum Drawn {
        case bar
    }

    @Published private(set) var barHeight: CGFloat = 0
    private(set) var drawn: [Drawn: CGRect] = [:]

    func place(_ view: Drawn, _ frame: CGRect?) {
        drawn[view] = frame
        let height = drawn[.bar]?.height ?? 0
        if barHeight != height {
            barHeight = height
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

    func close() {
        watch = nil
        #if !targetEnvironment(macCatalyst)
            systemPiP?.close()
            systemPiP = nil
        #endif
        show(.none)
        windowScene = nil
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
        host.ownsStatusBar = modal
        host.setNeedsStatusBarAppearanceUpdate()
        if modal != wasModal {
            // the modal flag is not known to hide another window, so the app's is hidden too
            host.below?.accessibilityElementsHidden = modal
            UIAccessibility.post(notification: .screenChanged, argument: nil)
        }
    }
}

/// Under the bar the status bar is the app's, as if the window were not there; the screen's own over it.
private final class CallLayerHost: UIHostingController<CallLayer> {
    weak var below: UIWindow?
    var ownsStatusBar = false

    override var childForStatusBarStyle: UIViewController? {
        ownsStatusBar ? nil : front
    }

    override var childForStatusBarHidden: UIViewController? {
        ownsStatusBar ? nil : front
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
