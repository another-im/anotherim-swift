import LocalAuthentication
import LockCore
import SwiftUI

enum PinCodeMode: Equatable {
    case setup
    case unlock
}

/// The six-digit gate over the backend's keyring (TACKY-MIGRATION.md §8.2):
/// setup encrypts the store under the PIN and binds it to this device; unlock
/// opens it with the PIN together with Face ID, Touch ID or the passcode (one
/// sheet, for the key that opens the messages), or with Face ID / Touch ID
/// alone through the device slots. A store from before the two tiers is
/// split on the first unlock, which the screen says while it runs.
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
    private var firstPin: String?
    private var biometricsTried = false

    init(mode: PinCodeMode, env: AppEnvironment) {
        self.mode = mode
        self.env = env
        updateText()
    }

    /// Whether the unlock screen offers Face ID / Touch ID: the device slot
    /// exists and the device can prompt.
    var canUnlockWithBiometrics: Bool {
        mode == .unlock && env.canUnlockWithBiometrics
    }

    /// The button's glyph: `faceid` or `touchid`, whatever the device has.
    var biometricsSymbolName: String {
        let context = LAContext()
        var error: NSError?
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
        switch context.biometryType {
        case .faceID: return "faceid"
        case .touchID: return "touchid"
        default: return "lock.open"
        }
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

    /// Face ID / Touch ID, then the device slot. A refusal shows the
    /// backend's words; a cancelled prompt shows nothing.
    func unlockWithBiometrics() async {
        guard canUnlockWithBiometrics, !isBusy else { return }
        isBusy = true
        let err = await env.unlockWithBiometrics(onSplitting: { [weak self] in self?.showSplitting() })
        isBusy = false
        splittingNotice = nil
        if let err, !err.isEmpty {
            fail(err)
        } else if err == nil {
            PinAttempts().recordSuccess()
        }
    }

    /// One automatic prompt when the unlock screen first appears.
    func promptBiometricsOnce() async {
        guard !biometricsTried, canUnlockWithBiometrics else { return }
        biometricsTried = true
        await unlockWithBiometrics()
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
        switch mode {
        case .unlock:
            await unlock()

        case .setup:
            await setup()
        }
    }

    private func setup() async {
        if firstPin == nil {
            if let problem = PinPolicy.problem(pinCode).map(Self.text) {
                fail(problem)
                return
            }
            firstPin = pinCode
            pinCode = ""
            updateText()
            return
        }

        guard firstPin == pinCode else {
            firstPin = nil
            updateText()
            fail(String(localized: .pinCodeNotMatch))
            return
        }

        isBusy = true
        let err = await env.setupPin(pinCode)
        isBusy = false
        if let err {
            // The store was not encrypted; start over and say why.
            firstPin = nil
            updateText()
            fail(err)
        }
    }

    /// The PIN, unless a wait after misses is still running (the web
    /// client's rule, `PinPolicy`): a miss counts, a success clears.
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
            PinAttempts().recordSuccess()

        case .refused:
            PinAttempts().recordFailure()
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
        let seconds = Int(PinAttempts().remainingWait().rounded(.up))
        guard seconds > 0 else { return nil }
        let left = Duration.seconds(seconds).formatted(.units(allowed: [.minutes, .seconds], width: .wide))
        return String(localized: "PinCode.wait", defaultValue: "Too many wrong PINs. Try again in \(left).")
    }

    private static func text(_ problem: PinProblem) -> String {
        switch problem {
        case .length:
            String(localized: "PinCode.strength.length", defaultValue: "The PIN must be \(PinPolicy.length) digits long.")
        case .digits:
            String(localized: "PinCode.strength.digits", defaultValue: "The PIN may contain digits only.")
        case .predictable:
            String(localized: "PinCode.strength.predictable", defaultValue: "Please choose a less predictable PIN.")
        }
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
        switch mode {
        case .unlock:
            title = String(localized: .pinCodeEnter)
            message = String(localized: .pinCodeMsg1)

        case .setup:
            title = firstPin == nil ?
                String(localized: .pinCodeCreate) :
                String(localized: .pinCodeRepeat)
            message = firstPin == nil ?
                String(localized: .pinCodeMsg2) :
                String(localized: .pinCodeConfirm)
        }
    }
}
