import SwiftUI

// MARK: - Screen
struct PinCodeScreen: View {
    @StateObject private var viewModel: PinCodeViewModel
    @State private var confirmingReset = false

    init(viewModel: PinCodeViewModel) {
        _viewModel = StateObject(wrappedValue: viewModel)
    }

    var body: some View {
        ZStack {
            Color.clear
                .background(.ultraThinMaterial)
                .ignoresSafeArea()

            VStack(spacing: 60) {
                Spacer()
                    .frame(height: 80)

                VStack(spacing: 24) {
                    Text(viewModel.title)
                        .font(SharedStyle.Fonts.head2semibold)
                        .foregroundStyle(SharedStyle.Colors.Text.main)

                    if let message = viewModel.message {
                        Text(message)
                            .font(SharedStyle.Fonts.body2)
                            .multilineTextAlignment(.center)
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                            .lineLimit(nil)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 16)
                    }

                    HStack(spacing: SharedStyle.Spacing.big) {
                        ForEach(0 ..< 6, id: \.self) { index in
                            PinDotView(isFilled: index < viewModel.pinCode.count)
                        }
                    }
                    .offset(x: viewModel.isShaking ? -8 : 0)
                    .animation(.easeInOut(duration: 0.08).repeatCount(3, autoreverses: true), value: viewModel.isShaking)
                }

                PinKeyboardView(
                    isDeleteVisible: !viewModel.pinCode.isEmpty,
                    biometricsSymbolName: viewModel.canUnlockWithBiometrics ? viewModel.biometricsSymbolName : nil,
                    onDigit: viewModel.appendDigit,
                    onDelete: viewModel.deleteDigit,
                    onBiometrics: {
                        Task {
                            await viewModel.unlockWithBiometrics()
                        }
                    }
                )

                if viewModel.mode == .unlock {
                    Button(String(localized: "PinCode.forgot", defaultValue: "Forgot PIN?")) {
                        confirmingReset = true
                    }
                    .font(SharedStyle.Fonts.body2)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                }

                Spacer()
            }
            .padding(SharedStyle.Padding.default)
            .disabled(viewModel.isBusy)
            .skeleton { viewModel.isBusy }

            // The one-time split of a store from before the two tiers,
            // above the busy keyboard rather than redacted with it.
            if let notice = viewModel.splittingNotice {
                VStack(spacing: SharedStyle.Spacing.big) {
                    ProgressView()
                    Text(notice)
                        .font(SharedStyle.Fonts.body2)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(SharedStyle.Colors.Text.main)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(SharedStyle.Padding.default)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                .padding(.horizontal, 32)
            }
        }
        .navigationBarBackButtonHidden()
        .confirmationDialog(
            String(localized: "PinCode.reset.title", defaultValue: "Start over without the PIN?"),
            isPresented: $confirmingReset,
            titleVisibility: .visible
        ) {
            Button(String(localized: "PinCode.reset.confirm", defaultValue: "Delete everything on this phone"), role: .destructive) {
                Task {
                    await viewModel.resetStore()
                }
            }
        } message: {
            Text(String(
                localized: "PinCode.reset.message",
                defaultValue: "Without the PIN this phone's messages and keys cannot be opened. Starting over deletes them and every account here; the accounts stay on their servers and can be signed in to again."
            ))
        }
        .task {
            await viewModel.promptBiometricsOnce()
        }
    }
}

// MARK: - Dots
private struct PinDotView: View {
    let isFilled: Bool

    var body: some View {
        Circle()
            .fill(isFilled ? SharedStyle.Colors.Shape.transparentLight : SharedStyle.Colors.Shape.transparentLight.opacity(0.3))
            .frame(width: 14, height: 14)
            .overlay(
                Circle()
                    .stroke(SharedStyle.Colors.Shape.transparentLight.opacity(0.5), lineWidth: 1)
            )
            .scaleEffect(isFilled ? 1.0 : 0.9)
            .animation(.spring(response: 0.3, dampingFraction: 0.6), value: isFilled)
    }
}

// MARK: - Style
private enum Style {
    static let buttonSize: CGFloat = 80
    static let buttonSpacing: CGFloat = 24
    static let buttonFont: Font = .system(size: 32, weight: .semibold, design: .rounded)
}

// MARK: - Keyboard
private struct PinKeyboardView: View {
    let isDeleteVisible: Bool
    /// `faceid` / `touchid` when the unlock screen may prompt; nil hides the button.
    let biometricsSymbolName: String?
    let onDigit: (String) -> Void
    let onDelete: () -> Void
    let onBiometrics: () -> Void

    var body: some View {
        // Pin Keyboard
        VStack(spacing: SharedStyle.Spacing.big) {
            // Buttons 1-9
            ForEach(0 ..< 3) { row in
                HStack(spacing: Style.buttonSpacing) {
                    ForEach(1 ..< 4) { column in
                        let number = row * 3 + column
                        PinNumberButton(number: "\(number)") {
                            onDigit("\(number)")
                        }
                    }
                }
            }

            // Bottom Row
            HStack(spacing: Style.buttonSpacing) {
                // Face ID / Touch ID
                if let biometricsSymbolName {
                    Button(action: onBiometrics) {
                        Image(systemName: biometricsSymbolName)
                            .font(Style.buttonFont)
                            .foregroundStyle(SharedStyle.Colors.Shape.transparentLight)
                    }
                    .frame(width: Style.buttonSize, height: Style.buttonSize, alignment: .leading)
                    .accessibilityLabel(String(localized: "PinCode.biometrics.button", defaultValue: "Unlock with Face ID or Touch ID"))
                } else {
                    Color.clear
                        .frame(width: Style.buttonSize, height: Style.buttonSize)
                }

                // Zero
                PinNumberButton(number: "0") {
                    onDigit("0")
                }

                // Delete Button
                Button(action: onDelete) {
                    Image(systemName: "delete.left.fill")
                        .font(Style.buttonFont)
                        .foregroundStyle(SharedStyle.Colors.Shape.transparentLight)
                }
                .frame(width: Style.buttonSize, height: Style.buttonSize, alignment: .trailing)
                .opacity(isDeleteVisible ? 1 : 0)
                .disabled(!isDeleteVisible)
            }
        }
    }
}

// MARK: - Number Buttons
private struct PinNumberButton: View {
    let number: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(number)
                .font(Style.buttonFont)
                .foregroundStyle(SharedStyle.Colors.Text.main)
                .frame(width: Style.buttonSize, height: Style.buttonSize)
                .background {
                    Circle()
                        .fill(SharedStyle.Colors.Shape.transparentLight.opacity(0.2))
                }
        }
        .buttonStyle(PressableButtonStyle())
    }
}
