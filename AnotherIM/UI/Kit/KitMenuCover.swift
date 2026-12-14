import SwiftUI
import UIKit

/// Where the kit's own menus are shown: a hosting controller of their own put over whatever is in front of the window,
/// the opener's environment handed to it once. A SwiftUI cover from a sheet's row was drawn anew, its menu opening
/// again, each time the screen under the sheet was drawn; this one is touched by nothing but its own state.
@MainActor
final class KitMenuCover {
    private weak var host: UIViewController?
    private var onClosed: (() -> Void)?

    var isOpen: Bool {
        host != nil
    }

    /// shown over the front of `window`, or of the key window when the opener has none yet
    func open(_ content: some View, environment: EnvironmentValues, in window: UIWindow?, onClosed: @escaping () -> Void) {
        guard host == nil, let front = Self.front(of: window) else { return }
        let keys = KitMenuKeys()
        let controller = KitMenuHost(rootView: AnyView(content.environment(\.self, environment).environment(keys)), keys: keys)
        controller.view.backgroundColor = .clear
        controller.modalPresentationStyle = .overFullScreen
        self.onClosed = onClosed
        host = controller
        front.present(controller, animated: false)
    }

    func close() {
        guard let host else { return }
        self.host = nil
        let closed = onClosed
        onClosed = nil
        guard let presenter = host.presentingViewController else { return closed?() ?? () }
        presenter.dismiss(animated: false) { closed?() }
    }

    /// the controller in front of `window`, or of the key window, for what is shown over everything
    static func front(of window: UIWindow?) -> UIViewController? {
        let window = window ?? UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)
        var front = window?.rootViewController
        while let next = front?.presentedViewController, !next.isBeingDismissed {
            front = next
        }
        return front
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
