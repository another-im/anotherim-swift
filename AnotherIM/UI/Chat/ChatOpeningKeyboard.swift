import Combine
import GameController
import UIKit

/// An opening chat that takes the keys (autofocus) keeps the keyboard's room under its composer from the first
/// frame: the field stands where the keyboard will hold it as both come in, where it rode up to the keyboard after.
/// The room is the last keyboard's height, given up to the keyboard itself once it is up.
@MainActor
final class ChatOpeningKeyboard: ObservableObject {
    /// The room kept under the composer, above the bottom safe area; zero once the keyboard holds the composer.
    @Published private(set) var reserve: CGFloat = 0

    private let defaults: UserDefaults
    private var shown: AnyCancellable?
    private var giveUp: Task<Void, Never>?

    static let heightKey = "chatKeyboardRoom"
    /// how long the room waits for a keyboard that does not come
    static let patience: Duration = .seconds(1)

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        shown = NotificationCenter.default
            .publisher(for: UIResponder.keyboardDidShowNotification)
            .sink { [weak self] note in
                let frame = (note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue
                MainActor.assumeIsolated { self?.keyboardShown(height: frame?.height ?? 0) }
            }
    }

    /// The chat opens and will ask for the keys: on an iPhone with no keyboard attached, the room is kept.
    func open(takesKeys: Bool) {
        guard takesKeys, UIDevice.current.userInterfaceIdiom == .phone, GCKeyboard.coalesced == nil else { return }
        hold(defaults.double(forKey: Self.heightKey))
    }

    func hold(_ room: CGFloat) {
        guard room > 0 else { return }
        reserve = room
        giveUp?.cancel()
        giveUp = Task { [weak self] in
            try? await Task.sleep(for: Self.patience)
            guard !Task.isCancelled else { return }
            self?.reserve = 0
        }
    }

    func keyboardShown(height: CGFloat, bottomInset: CGFloat = ChatOpeningKeyboard.bottomInset) {
        giveUp?.cancel()
        let room = Self.room(keyboardHeight: height, bottomInset: bottomInset)
        if room > 0 {
            defaults.set(Double(room), forKey: Self.heightKey)
        }
        if reserve != 0 {
            reserve = 0
        }
    }

    /// how far a keyboard lifts the composer: its height above the bottom safe area
    nonisolated static func room(keyboardHeight: CGFloat, bottomInset: CGFloat) -> CGFloat {
        max(0, keyboardHeight - bottomInset)
    }

    private static var bottomInset: CGFloat {
        UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow }
            .first?.safeAreaInsets.bottom ?? 0
    }
}
