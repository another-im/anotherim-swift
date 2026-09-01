import SwiftUI

enum PinCodeMode: Equatable {
    case setup
    case unlock
}

@MainActor
final class PinCodeViewModel: ObservableObject {
    @Published private(set) var pinCode = ""
    @Published private(set) var title = ""
    @Published private(set) var message: String?
    @Published private(set) var isShaking = false
    @Published private(set) var isBusy = false

    private let mode: PinCodeMode
    private let env: AppEnvironment
    private var firstPin: String?

    init(mode: PinCodeMode, env: AppEnvironment) {
        self.mode = mode
        self.env = env
        updateText()
    }

    func appendDigit(_ digit: String) {
        guard pinCode.count < 6 else { return }
        pinCode += digit
        guard pinCode.count == 6 else { return }
        Task {
            await submit()
        }
    }

    func deleteDigit() {
        guard !pinCode.isEmpty else { return }
        pinCode.removeLast()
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
        await env.setupPin(pinCode)
        isBusy = false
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
