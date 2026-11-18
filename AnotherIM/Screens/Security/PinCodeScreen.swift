import SwiftUI

// MARK: - Screen
struct PinCodeScreen: View {
    @StateObject private var viewModel: PinCodeViewModel
    @State private var confirmingReset = false
    @State private var viewport: CGSize = .zero

    init(viewModel: PinCodeViewModel) {
        _viewModel = StateObject(wrappedValue: viewModel)
    }

    var body: some View {
        ZStack {
            Color.clear
                .background(.ultraThinMaterial)
                .ignoresSafeArea()

            // Spread over the screen while it all fits; scrolled when the
            // text is too large for it.
            ViewThatFits(in: .vertical) {
                content
                ScrollView {
                    content
                }
            }
            .onGeometryChange(for: CGSize.self) { geometry in
                geometry.size
            } action: { size in
                viewport = size
            }

            // The one-time split of a store from before the two tiers,
            // above the busy keyboard rather than redacted with it.
            if let notice = viewModel.splittingNotice {
                VStack(spacing: SharedStyle.Space.x16) {
                    ProgressView()
                    Text(notice)
                        .font(SharedStyle.Fonts.callout)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(SharedStyle.Colors.Text.main)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(SharedStyle.Space.x16)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                .padding(.horizontal, SharedStyle.Space.x32)
            }
        }
        .navigationBarBackButtonHidden()
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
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
                defaultValue: "Without the PIN this phone's messages and keys cannot be opened. Starting over deletes them and every account here; the accounts stay on their servers and can be signed in to again"
            ))
        }
    }
}

private extension PinCodeScreen {
    var content: some View {
        VStack(spacing: 0) {
            Spacer(minLength: SharedStyle.Space.x16)
                .frame(maxHeight: 80)

            VStack(spacing: SharedStyle.Space.x24) {
                Text(viewModel.title)
                    .font(SharedStyle.Fonts.title3.weight(.semibold))
                    .foregroundStyle(SharedStyle.Colors.Text.main)

                if let message = viewModel.message {
                    Text(message)
                        .font(SharedStyle.Fonts.callout)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                        .lineLimit(nil)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, SharedStyle.Space.x16)
                }

                HStack(spacing: SharedStyle.Space.x16) {
                    ForEach(0 ..< 6, id: \.self) { index in
                        PinDotView(isFilled: index < viewModel.pinCode.count)
                    }
                }
                .offset(x: viewModel.isShaking ? -8 : 0)
                .animation(.easeInOut(duration: 0.08).repeatCount(3, autoreverses: true), value: viewModel.isShaking)
            }

            Spacer(minLength: Style.minimumGap)
                .frame(maxHeight: 60)

            PinKeyboardView(
                buttonSize: buttonSize,
                isDeleteVisible: !viewModel.pinCode.isEmpty,
                biometricsSymbolName: nil,
                onDigit: viewModel.appendDigit,
                onDelete: viewModel.deleteDigit,
                onBiometrics: {}
            )

            if viewModel.mode == .unlock {
                Spacer(minLength: Style.minimumGap)
                    .frame(maxHeight: 60)

                Button(String(localized: "PinCode.forgot", defaultValue: "Forgot PIN?")) {
                    confirmingReset = true
                }
                .font(SharedStyle.Fonts.callout)
                .foregroundStyle(SharedStyle.Colors.Text.sub)
            }

            Spacer(minLength: 0)
        }
        .padding(SharedStyle.Space.x16)
        .frame(maxWidth: .infinity)
        .disabled(viewModel.isBusy)
        .skeleton { viewModel.isBusy }
    }

    /// 80 pt keys where they fit; a 4" or 4.7" screen gets smaller ones
    /// rather than a keypad that runs off its bottom.
    var buttonSize: CGFloat {
        guard viewport.height > 0 else { return Style.buttonSize }
        let byHeight = (viewport.height - Style.reservedHeight - 3 * SharedStyle.Space.x16) / 4
        let byWidth = (viewport.width - 2 * SharedStyle.Space.x16 - 2 * Style.buttonSpacing) / 3
        return max(Style.minimumButtonSize, min(Style.buttonSize, byHeight, byWidth))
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
    static let minimumButtonSize: CGFloat = 56
    static let buttonSpacing: CGFloat = 24
    static let minimumGap: CGFloat = 24
    /// What the keypad leaves to the title, the dots, "Forgot PIN?", the
    /// gaps and the padding.
    static let reservedHeight: CGFloat = 250

    static func buttonFont(for size: CGFloat) -> Font {
        .system(size: 32 * size / buttonSize, weight: .semibold)
    }
}

// MARK: - Keyboard
private struct PinKeyboardView: View {
    let buttonSize: CGFloat
    let isDeleteVisible: Bool
    /// `faceid` / `touchid` when the unlock screen may prompt; nil hides the button.
    let biometricsSymbolName: String?
    let onDigit: (String) -> Void
    let onDelete: () -> Void
    let onBiometrics: () -> Void

    var body: some View {
        // Pin Keyboard
        VStack(spacing: SharedStyle.Space.x16) {
            // Buttons 1-9
            ForEach(0 ..< 3) { row in
                HStack(spacing: Style.buttonSpacing) {
                    ForEach(1 ..< 4) { column in
                        let number = row * 3 + column
                        PinNumberButton(number: "\(number)", size: buttonSize) {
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
                            .font(Style.buttonFont(for: buttonSize))
                            .foregroundStyle(SharedStyle.Colors.Shape.transparentLight)
                    }
                    .frame(width: buttonSize, height: buttonSize, alignment: .leading)
                    .accessibilityLabel(String(localized: "PinCode.biometrics.button", defaultValue: "Unlock with Face ID or Touch ID"))
                } else {
                    Color.clear
                        .frame(width: buttonSize, height: buttonSize)
                }

                // Zero
                PinNumberButton(number: "0", size: buttonSize) {
                    onDigit("0")
                }

                // Delete Button
                Button(action: onDelete) {
                    Image(systemName: "delete.left.fill")
                        .font(Style.buttonFont(for: buttonSize))
                        .foregroundStyle(SharedStyle.Colors.Shape.transparentLight)
                }
                .frame(width: buttonSize, height: buttonSize, alignment: .trailing)
                .accessibilityLabel(String(localized: "PinCode.deleteDigit", defaultValue: "Delete"))
                .opacity(isDeleteVisible ? 1 : 0)
                .disabled(!isDeleteVisible)
            }
        }
    }
}

// MARK: - Number Buttons
private struct PinNumberButton: View {
    let number: String
    let size: CGFloat
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(number)
                .font(Style.buttonFont(for: size))
                .foregroundStyle(SharedStyle.Colors.Text.main)
                .frame(width: size, height: size)
                .background {
                    Circle()
                        .fill(SharedStyle.Colors.Shape.transparentLight.opacity(0.2))
                }
        }
        .buttonStyle(PressableButtonStyle())
    }
}
