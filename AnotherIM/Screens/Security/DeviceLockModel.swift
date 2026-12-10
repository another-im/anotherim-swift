import LocalAuthentication
import SwiftUI

/// The app's lock is the phone's own, as on Android (the user, 2026-11-09:
/// "PIN code we should use system"): no PIN of the app's, the system's
/// sheet instead -- Face ID or Touch ID, the iPhone passcode when they fail
/// or are off -- which releases the key the messages open with
/// (`AppPresenceKey`, K2). `setup` encrypts a fresh store with this device's
/// keys (`AppEnvironment.setupDeviceLock`); `unlock` opens it at every cold
/// start and after an auto-lock or Lock now (`unlockWithDevice`). The sheet
/// comes up by itself once as the screen appears; the button asks again.
@MainActor
final class DeviceLockModel: ObservableObject {
    enum Mode: Equatable {
        case setup
        case unlock
    }

    @Published private(set) var isBusy = false
    @Published private(set) var message: String?
    /// While a store from before the two tiers is split on its first unlock.
    @Published private(set) var splittingNotice: String?

    let mode: Mode

    private let env: AppEnvironment
    /// Asked since the app last became active; cleared when it leaves.
    private var promptedOnce = false

    init(mode: Mode, env: AppEnvironment) {
        self.mode = mode
        self.env = env
    }

    /// What the phone asks with: Face ID, Touch ID, or only the passcode.
    var biometryType: LABiometryType {
        let context = LAContext()
        var error: NSError?
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
        return context.biometryType
    }

    var symbolName: String {
        switch biometryType {
        case .faceID: "faceid"
        case .touchID: "touchid"
        default: "lock.fill"
        }
    }

    var buttonTitle: String {
        switch (mode, biometryType) {
        case (.setup, _):
            String(localized: "DeviceLock.setup.button", defaultValue: "Continue")

        case (.unlock, .faceID):
            String(localized: "DeviceLock.unlock.faceID", defaultValue: "Unlock with Face ID")

        case (.unlock, .touchID):
            String(localized: "DeviceLock.unlock.touchID", defaultValue: "Unlock with Touch ID")

        default:
            String(localized: "DeviceLock.unlock.passcode", defaultValue: "Unlock")
        }
    }

    var title: String {
        switch mode {
        case .setup:
            String(localized: "DeviceLock.setup.title", defaultValue: "Protect your messages")

        case .unlock:
            String(localized: "DeviceLock.unlock.title", defaultValue: "another.im is locked")
        }
    }

    /// The locked screen needs none: its button says how it opens.
    var subtitle: String? {
        switch mode {
        case .setup:
            String(localized: "DeviceLock.setup.message", defaultValue: "Opens with Face ID or your passcode")

        case .unlock:
            nil
        }
    }

    /// The sheet once each time the app comes to the front while locked.
    /// Asked only as the screen appeared, a Mac's launch (the window not yet
    /// key) had the system turn it down, and the screen then waited on its
    /// button: the Touch ID key the reader pressed, with no sheet up, put
    /// the Mac to sleep (the user, 2026-11-10).
    func promptOnce() async {
        guard !promptedOnce else { return }
        promptedOnce = true
        await run()
    }

    /// The app left the front: the next time it comes back asks again.
    func resign() {
        promptedOnce = false
    }

    /// The system's sheet, then the store. A cancelled sheet says nothing.
    func run() async {
        guard !isBusy else { return }
        isBusy = true
        message = nil
        let error: String?
        switch mode {
        case .setup:
            error = await env.setupDeviceLock()

        case .unlock:
            error = await env.unlockWithDevice(onSplitting: { [weak self] in
                self?.splittingNotice = String(
                    localized: "PinCode.splitting",
                    defaultValue: "Updating your vault…"
                )
            })
        }
        isBusy = false
        splittingNotice = nil
        if let error, !error.isEmpty {
            message = error
            Vibration.error.vibrate()
        }
    }

    /// "Start over": the store and every account on this phone go
    /// (`AppEnvironment.resetStore`), for a phone whose keys no longer open it.
    func resetStore() async {
        guard mode == .unlock, !isBusy else { return }
        isBusy = true
        let error = await env.resetStore()
        isBusy = false
        if let error {
            message = error
        }
    }
}
