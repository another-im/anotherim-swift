import LocalAuthentication
import SwiftUI

enum PinCodeMode: Equatable {
    case setup
    case unlock
}

/// The six-digit gate over the backend's keyring (TACKY-MIGRATION.md §8.2):
/// setup encrypts the store under the PIN and binds it to this device; unlock
/// opens it with the PIN, or with Face ID / Touch ID through the device slot.
@MainActor
final class PinCodeViewModel: ObservableObject {
    @Published private(set) var pinCode = ""
    @Published private(set) var title = ""
    @Published private(set) var message: String?
    @Published private(set) var isShaking = false
    @Published private(set) var isBusy = false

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
        let err = await env.unlockWithBiometrics()
        isBusy = false
        if let err, !err.isEmpty {
            fail(err)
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

    private func unlock() async {
        isBusy = true
        let err = await env.unlock(pin: pinCode)
        isBusy = false
        if err != nil {
            fail(String(localized: .pinCodeWrong))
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
