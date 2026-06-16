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
    private let services: AppServices
    private var firstPin: String?

    init(mode: PinCodeMode, services: AppServices) {
        self.mode = mode
        self.services = services
        updateText()
    }

    func appendDigit(_ digit: String) {
        guard pinCode.count < 6 else {
            return
        }

        pinCode += digit

        guard pinCode.count == 6 else {
            return
        }

        Task {
            await submit()
        }
    }

    func deleteDigit() {
        guard !pinCode.isEmpty else {
            return
        }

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
            fail(L10n.PinCode.notMatch)
            return
        }

        isBusy = true
        await services.setupPin(pinCode, confirmation: pinCode)
        isBusy = false
    }

    private func unlock() async {
        isBusy = true
        await services.unlock(pin: pinCode)
        isBusy = false

        if services.lastErrorText != nil {
            fail(L10n.PinCode.wrong)
        }
    }

    private func fail(_ text: String) {
        pinCode = ""
        message = text
        isShaking = true

        Task {
            try? await Task.sleep(for: .milliseconds(300))
            isShaking = false
        }
    }

    private func updateText() {
        switch mode {
        case .unlock:
            title = L10n.PinCode.enter
            message = L10n.PinCode.msg1

        case .setup:
            title = firstPin == nil ? L10n.PinCode.create : L10n.PinCode.repeat
            message = firstPin == nil ? L10n.PinCode.msg2 : L10n.PinCode.confirm
        }
    }
}
