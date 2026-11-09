import SwiftUI

enum PinCodeMode: Equatable {
    case unlock
}

/// The six-digit PIN of a store set up before the app dropped its PIN for
/// the phone's own lock (`DeviceLockScreen`): shown only when this device's
/// slots cannot open the store, it opens it once with the PIN together with
/// Face ID, Touch ID or the passcode (one sheet, for the key that opens the
/// messages), and the unlock then gives the store its device slots and
/// removes the PIN (`AppEnvironment.dropThePin`). A store from before the
/// two tiers is split on that unlock, which the screen says while it runs.
@MainActor
final class PinCodeViewModel: ObservableObject {
    @Published private(set) var pinCode = ""
    @Published private(set) var title = ""
    @Published private(set) var message: String?
    @Published private(set) var isShaking = false
    @Published private(set) var isBusy = false
    /// While the one-time split runs: the words the screen shows over the
    /// busy keyboard.
    @Published private(set) var splittingNotice: String?

    let mode: PinCodeMode

    private let env: AppEnvironment

    init(mode: PinCodeMode, env: AppEnvironment) {
        self.mode = mode
        self.env = env
        updateText()
    }

    func appendDigit(_ digit: String) {
        guard !isBusy, pinCode.count < 6 else { return }
        pinCode += digit
        guard pinCode.count == 6 else { return }
        Task {
            await submit()
        }
    }

    func deleteDigit() {
        guard !isBusy, !pinCode.isEmpty else { return }
        pinCode.removeLast()
    }

    /// "Forgot PIN?": the store and every account on this phone go, and the
    /// app starts over at the PIN setup (`AppEnvironment.resetStore`).
    func resetStore() async {
        guard mode == .unlock, !isBusy else { return }
        isBusy = true
        let err = await env.resetStore()
        isBusy = false
        if let err {
            fail(err)
        }
    }

    private func submit() async {
        await unlock()
    }

    /// The PIN, unless a wait after misses is still running (the web
    /// client's rule, `AppPinPolicy`): a miss counts, a success clears.
    private func unlock() async {
        if let wait = waitMessage() {
            fail(wait)
            return
        }
        isBusy = true
        let result = await env.unlock(pin: pinCode, onSplitting: { [weak self] in self?.showSplitting() })
        isBusy = false
        splittingNotice = nil
        switch result {
        case .opened:
            AppPinPolicy.recordSuccess()

        case .refused:
            AppPinPolicy.recordFailure()
            fail(waitMessage() ?? String(localized: .pinCodeWrong))

        case .notPresent(let text):
            // Face ID or the passcode was not given: no PIN miss, and a
            // cancelled sheet says nothing.
            if text.isEmpty {
                pinCode = ""
                updateText()
            } else {
                fail(text)
            }
        }
    }

    /// The one-time split of a store from before the two tiers: every
    /// account's store is re-encrypted, which takes a moment.
    private func showSplitting() {
        splittingNotice = String(
            localized: "PinCode.splitting",
            defaultValue: "Updating your vault… Your messages get a key of their own, which only you can open."
        )
    }

    /// "Try again in …" while a wait runs, else nil.
    private func waitMessage() -> String? {
        let seconds = Int(AppPinPolicy.remainingWait().rounded(.up))
        guard seconds > 0 else { return nil }
        let left = Duration.seconds(seconds).formatted(.units(allowed: [.minutes, .seconds], width: .wide))
        return String(localized: "PinCode.wait", defaultValue: "Too many wrong PINs. Try again in \(left).")
    }

    private func fail(_ text: String) {
        pinCode = ""
        message = text
        isShaking = true
        Vibration.error.vibrate()

        Task {
            try? await Task.sleep(for: .milliseconds(300))
            isShaking = false
        }
    }

    private func updateText() {
        title = String(localized: .pinCodeEnter)
        message = String(localized: .pinCodeMsg1)
    }
}
