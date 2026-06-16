import SwiftUI

struct PinCodeScreen: View {
    @Environment(\.router) var router

    @State private var pinCode: String = ""
    @State private var isShaking = false

    let pinCorrect: (String) -> Bool

    enum Const {
        static let pinCodeLength: Int = 6
    }

    enum Style {
        static let buttonSize: CGFloat = 80
        static let buttonSpacing: CGFloat = 24
        static let buttonFont: Font = .system(size: 32, weight: .semibold, design: .rounded)
    }

    var body: some View {
        ZStack {
            // Blur background
            Color.clear
                .background(.ultraThinMaterial)
                .ignoresSafeArea()

            VStack(spacing: 60) {
                Spacer()

                // Title
                VStack(spacing: 40) {
                    Text(L10n.PinCode.title)
                        .font(.head2semibold)
                        .foregroundStyle(Color.Material.Text.main)

                    // Pin Dots
                    HStack(spacing: UIConstants.bigSpacing) {
                        ForEach(0 ..< Const.pinCodeLength, id: \.self) { index in
                            PinDotView(isFilled: index < pinCode.count)
                        }
                    }
                    .offset(x: isShaking ? -8 : 0)
                    .animation(.easeInOut(duration: 0.08).repeatCount(3, autoreverses: true), value: isShaking)
                }

                // Pin Keyboard
                VStack(spacing: UIConstants.bigSpacing) {
                    // Buttons 1-9
                    ForEach(0 ..< 3) { row in
                        HStack(spacing: Style.buttonSpacing) {
                            ForEach(1 ..< 4) { column in
                                let number = row * 3 + column
                                PinNumberButton(number: "\(number)") {
                                    addDigit("\(number)")
                                }
                            }
                        }
                    }

                    // Bottom Row
                    HStack(spacing: Style.buttonSpacing) {
                        Color.clear
                            .frame(width: Style.buttonSize, height: Style.buttonSize)

                        // Zero
                        PinNumberButton(number: "0") {
                            addDigit("0")
                        }

                        // Delete Button
                        Button(action: deleteDigit) {
                            Image(systemName: "delete.left.fill")
                                .font(Style.buttonFont)
                                .foregroundStyle(Color.Material.Shape.transparentLight)
                        }
                        .frame(width: Style.buttonSize, height: Style.buttonSize, alignment: .trailing)
                        .opacity(pinCode.isEmpty ? 0 : 1)
                        .disabled(pinCode.isEmpty)
                    }
                }

                Spacer()
            }
            .padding(UIConstants.defaultPadding)
        }
        .navigationBarBackButtonHidden()
    }

    private func addDigit(_ digit: String) {
        guard pinCode.count < Const.pinCodeLength else { return }
        pinCode += digit

        let impactFeedback = UIImpactFeedbackGenerator(style: .light)
        impactFeedback.impactOccurred()

        if pinCode.count == Const.pinCodeLength {
            if pinCorrect(pinCode) {
                pinSuccess()
            } else {
                pinError()
            }
        }
    }

    private func deleteDigit() {
        guard !pinCode.isEmpty else { return }

        pinCode.removeLast()

        let impactFeedback = UIImpactFeedbackGenerator(style: .light)
        impactFeedback.impactOccurred()
    }

    private func pinSuccess() {
        let notificationFeedback = UINotificationFeedbackGenerator()
        notificationFeedback.notificationOccurred(.success)

        router.dismissModal()
    }

    private func pinError() {
        pinCode = ""
        isShaking = true

        let notificationFeedback = UINotificationFeedbackGenerator()
        notificationFeedback.notificationOccurred(.error)

        Task { @MainActor in
            try? await Task.sleep(for: .seconds(0.3))
            isShaking = false
        }
    }
}

// MARK: - Dots

private struct PinDotView: View {
    let isFilled: Bool

    var body: some View {
        Circle()
            .fill(isFilled ? Color.Material.Shape.transparentLight : Color.Material.Shape.transparentLight.opacity(0.3))
            .frame(width: 14, height: 14)
            .overlay(
                Circle()
                    .stroke(Color.Material.Shape.transparentLight.opacity(0.5), lineWidth: 1)
            )
            .scaleEffect(isFilled ? 1.0 : 0.9)
            .animation(.spring(response: 0.3, dampingFraction: 0.6), value: isFilled)
    }
}

// MARK: - Number Buttons

private struct PinNumberButton: View {
    let number: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(number)
                .font(PinCodeScreen.Style.buttonFont)
                .foregroundStyle(Color.Material.Text.main)
                .frame(width: PinCodeScreen.Style.buttonSize, height: PinCodeScreen.Style.buttonSize)
                .background {
                    Circle()
                        .fill(Color.Material.Shape.transparentLight.opacity(0.2))
                }
        }
        .buttonStyle(PressableButtonStyle())
    }
}
