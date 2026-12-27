import SwiftUI
import UIKit

/// Where the kit's own menus are shown: a window of their own over the opener's, the opener's environment handed to
/// it once. A SwiftUI cover from a sheet's row was drawn anew, its menu opening again, each time the screen under the
/// sheet was drawn; this one is touched by nothing but its own state. A controller presented over the app hid the
/// keyboard of the field under it, the row under the lifted copy going down with it; a window beside it leaves it up.
@MainActor
final class KitMenuCover {
    private var cover: UIWindow?
    private weak var opener: UIWindow?
    private var onClosed: (() -> Void)?

    init() {
        KitScreenKeyboard.watch()
    }

    var isOpen: Bool {
        cover != nil
    }

    /// shown over `window`, or over the key window when the opener has none yet; with an on-screen keyboard up the
    /// menu stands clear of it and the keys stay with its field, as taking them would put it down
    func open(_ content: some View, environment: EnvironmentValues, in window: UIWindow?, onClosed: @escaping () -> Void) {
        guard cover == nil, let below = window ?? Self.keyWindow, let scene = below.windowScene else { return }
        let keys = KitMenuKeys()
        var environment = environment
        if let full = environment.kitFullTypeSize {
            environment.dynamicTypeSize = full
            environment.kitFullTypeSize = nil
        }
        let controller = KitMenuHost(rootView: AnyView(content.environment(keys).environment(\.self, environment)), keys: keys)
        controller.view.backgroundColor = .clear
        let typing = KitScreenKeyboard.cover(of: below)
        controller.additionalSafeAreaInsets.bottom = typing
        let cover = UIWindow(windowScene: scene)
        cover.windowLevel = below.windowLevel + 0.5
        cover.rootViewController = controller
        self.cover = cover
        opener = below
        self.onClosed = onClosed
        if typing > 0 {
            cover.isHidden = false
        } else {
            cover.makeKeyAndVisible()
        }
    }

    func close() {
        guard let cover else { return }
        self.cover = nil
        let closed = onClosed
        onClosed = nil
        if cover.isKeyWindow { opener?.makeKey() }
        cover.isHidden = true
        cover.windowScene = nil
        closed?()
    }

    private static var keyWindow: UIWindow? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)
    }

    /// the controller in front of `window`, or of the key window, for what is shown over everything
    static func front(of window: UIWindow?) -> UIViewController? {
        var front = (window ?? keyWindow)?.rootViewController
        while let next = front?.presentedViewController, !next.isBeingDismissed {
            front = next
        }
        return front
    }
}

/// The on-screen keyboard's frame as the system last told it, watched from the first menu on: a window shown over it
/// later is not told where it stands.
@MainActor
enum KitScreenKeyboard {
    private static var frame = CGRect.zero
    private static weak var screen: UIScreen?
    private static var watching: NSObjectProtocol?

    static func watch() {
        guard watching == nil else { return }
        watching = NotificationCenter.default.addObserver(forName: UIResponder.keyboardWillChangeFrameNotification, object: nil, queue: .main) { note in
            let end = (note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue ?? .zero
            let screen = note.object as? UIScreen
            MainActor.assumeIsolated {
                frame = end
                Self.screen = screen
            }
        }
    }

    /// puts the keyboard over `window` away, counted as gone from here on: the system tells its frame as it goes down
    static func dismiss(in window: UIWindow?) {
        guard let window, cover(of: window) > 0, window.endEditing(true) else { return }
        frame = .zero
    }

    /// how much of `window` the keyboard covers above its own safe area's foot
    static func cover(of window: UIWindow) -> CGFloat {
        guard let screen = screen ?? window.windowScene?.screen else { return 0 }
        let keyboard = window.convert(frame, from: screen.coordinateSpace)
        return overlap(keyboard, window: window.bounds, safeBottom: window.safeAreaInsets.bottom)
    }

    nonisolated static func overlap(_ keyboard: CGRect, window: CGRect, safeBottom: CGFloat) -> CGFloat {
        guard keyboard.height > 0, keyboard.minY < window.maxY, keyboard.maxY > window.minY else { return 0 }
        return max(0, window.maxY - max(keyboard.minY, window.minY) - safeBottom)
    }
}

/// The keys of an open menu from a keyboard: Esc closes it (`KitLiftOverlay`), the arrows walk its lines and Return
/// acts on the one lit (`KitMenuPanel`).
@MainActor
@Observable
final class KitMenuKeys {
    enum Key {
        case up
        case down
        case left
        case right
        case enter
    }

    /// the line lit by the arrows or the pointer
    var lit: String?
    /// a field in the menu has the keys: only Esc is the menu's, the rest type
    @ObservationIgnored var takesTyping = false
    @ObservationIgnored var onEscape: () -> Void = {}
    @ObservationIgnored var onKey: (Key) -> Void = { _ in }
}

/// the menu's own host, first responder while it is up, so the keys come to the menu and not to the chat under it
private final class KitMenuHost: UIHostingController<AnyView> {
    private let keys: KitMenuKeys

    init(rootView: AnyView, keys: KitMenuKeys) {
        self.keys = keys
        super.init(rootView: rootView)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    override var canBecomeFirstResponder: Bool {
        true
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard view.window?.isKeyWindow == true else { return }
        becomeFirstResponder()
    }

    override var keyCommands: [UIKeyCommand]? {
        let escape = UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(escape))
        escape.wantsPriorityOverSystemBehavior = true
        guard !keys.takesTyping else { return [escape] }
        let commands = [
            escape,
            UIKeyCommand(input: UIKeyCommand.inputUpArrow, modifierFlags: [], action: #selector(up)),
            UIKeyCommand(input: UIKeyCommand.inputDownArrow, modifierFlags: [], action: #selector(down)),
            UIKeyCommand(input: UIKeyCommand.inputLeftArrow, modifierFlags: [], action: #selector(left)),
            UIKeyCommand(input: UIKeyCommand.inputRightArrow, modifierFlags: [], action: #selector(right)),
            UIKeyCommand(input: "\r", modifierFlags: [], action: #selector(enter)),
            UIKeyCommand(input: " ", modifierFlags: [], action: #selector(enter))
        ]
        commands.forEach { $0.wantsPriorityOverSystemBehavior = true }
        return commands
    }

    @objc private func escape() {
        keys.onEscape()
    }

    @objc private func up() {
        keys.onKey(.up)
    }

    @objc private func down() {
        keys.onKey(.down)
    }

    @objc private func left() {
        keys.onKey(.left)
    }

    @objc private func right() {
        keys.onKey(.right)
    }

    @objc private func enter() {
        keys.onKey(.enter)
    }
}
