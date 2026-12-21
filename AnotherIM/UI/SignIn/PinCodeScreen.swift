import SwiftUI

/// The six-digit PIN of a store from before the phone's own lock (`PinCodeViewModel`): the title, the line the
/// model has to say, six dots that shake on a wrong PIN, the system's keypad look (round keys on a pale wash) and
/// Forgot PIN?, which offers Start over. A key's side follows the room the window leaves, 56 to 80; a typed digit
/// from a hardware keyboard counts too.
struct PinCodeScreen: View {
    @StateObject private var viewModel: PinCodeViewModel
    @State private var confirmingReset = false
    @State private var viewport: CGSize = .zero

    init(viewModel: PinCodeViewModel) {
        _viewModel = StateObject(wrappedValue: viewModel)
    }

    private enum Metrics {
        static let key: CGFloat = 80
        static let leastKey: CGFloat = 56
        static let keyGap: CGFloat = 24
        static let dot: CGFloat = 14
        /// what the keypad leaves to the title, the dots, Forgot PIN?, the gaps and the padding
        static let reserved: CGFloat = 250
    }

    var body: some View {
        ZStack {
            Rectangle().fill(.thickMaterial).ignoresSafeArea()
            ViewThatFits(in: .vertical) {
                content
                ScrollView { content }
            }
            .onGeometryChange(for: CGSize.self) { $0.size } action: { viewport = $0 }

            if let notice = viewModel.splittingNotice {
                VStack(spacing: SharedStyle.Space.x12) {
                    ProgressView()
                    Text(notice)
                        .font(SharedStyle.Fonts.subheadline)
                        .foregroundStyle(SharedStyle.Colors.Text.main)
                        .multilineTextAlignment(.center)
                }
                .padding(SharedStyle.Space.x16)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: SharedStyle.Radius.medium, style: .continuous))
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
                Task { await viewModel.resetStore() }
            }
        } message: {
            Text(String(
                localized: "PinCode.reset.message",
                defaultValue: "Without the PIN this phone's messages and keys cannot be opened. Starting over deletes them and every account here; the accounts stay on their servers and can be signed in to again"
            ))
        }
    }

    private var content: some View {
        VStack(spacing: 0) {
            Spacer(minLength: SharedStyle.Space.x16)
                .frame(maxHeight: 80)
            VStack(spacing: SharedStyle.Space.x24) {
                Text(viewModel.title)
                    .font(SharedStyle.Fonts.title2.weight(.semibold))
                    .foregroundStyle(SharedStyle.Colors.Text.main)
                    .accessibilityAddTraits(.isHeader)
                if let message = viewModel.message {
                    Text(message)
                        .font(SharedStyle.Fonts.subheadline)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, SharedStyle.Space.x16)
                }
                dots
            }
            Spacer(minLength: SharedStyle.Space.x24)
                .frame(maxHeight: 60)
            keypad
            if viewModel.mode == .unlock {
                Spacer(minLength: SharedStyle.Space.x24)
                    .frame(maxHeight: 60)
                Button(String(localized: "PinCode.forgot", defaultValue: "Forgot PIN?")) {
                    confirmingReset = true
                }
                .buttonStyle(.borderless)
                .font(SharedStyle.Fonts.subheadline)
                .foregroundStyle(SharedStyle.Colors.Text.sub)
                .frame(minHeight: SharedStyle.Size.hitTarget)
            }
            Spacer(minLength: 0)
        }
        .padding(SharedStyle.Space.x16)
        .frame(maxWidth: .infinity)
        .disabled(viewModel.isBusy)
        .opacity(viewModel.isBusy ? SharedStyle.Dim.muted : 1)
        .background {
            PinHardwareKeys(onDigit: viewModel.appendDigit, onDelete: viewModel.deleteDigit)
        }
    }

    private var dots: some View {
        HStack(spacing: SharedStyle.Space.x16) {
            ForEach(0 ..< 6, id: \.self) { index in
                let isFilled = index < viewModel.pinCode.count
                Circle()
                    .fill(isFilled ? SharedStyle.Colors.Text.main : Color.clear)
                    .overlay(Circle().strokeBorder(SharedStyle.Colors.Text.sub, lineWidth: 1))
                    .frame(width: Metrics.dot, height: Metrics.dot)
                    .scaleEffect(isFilled ? 1 : 0.9)
                    .animation(.spring(response: 0.3, dampingFraction: 0.6), value: isFilled)
            }
        }
        .offset(x: viewModel.isShaking ? -8 : 0)
        .animation(.easeInOut(duration: 0.08).repeatCount(3, autoreverses: true), value: viewModel.isShaking)
        .accessibilityElement()
        .accessibilityLabel(String(localized: "PinCode.dots", defaultValue: "\(viewModel.pinCode.count) of 6 digits"))
    }

    private var keypad: some View {
        let side = keySide
        return VStack(spacing: SharedStyle.Space.x16) {
            ForEach(0 ..< 3) { row in
                HStack(spacing: Metrics.keyGap) {
                    ForEach(1 ..< 4) { column in
                        digit(String(row * 3 + column), side: side)
                    }
                }
            }
            HStack(spacing: Metrics.keyGap) {
                Color.clear.frame(width: side, height: side)
                digit("0", side: side)
                Button(action: viewModel.deleteDigit) {
                    Image(systemName: "delete.left")
                        .font(SharedStyle.Fonts.shapeGlyph(side * 0.32, weight: .medium))
                        .foregroundStyle(SharedStyle.Colors.Text.main)
                        .frame(width: side, height: side)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "PinCode.deleteDigit", defaultValue: "Delete"))
                .opacity(viewModel.pinCode.isEmpty ? 0 : 1)
                .disabled(viewModel.pinCode.isEmpty)
            }
        }
    }

    private func digit(_ number: String, side: CGFloat) -> some View {
        Button {
            viewModel.appendDigit(number)
        } label: {
            Text(verbatim: number)
                .font(SharedStyle.Fonts.shapeGlyph(side * 0.4, weight: .regular))
                .foregroundStyle(SharedStyle.Colors.Text.main)
                .frame(width: side, height: side)
        }
        .buttonStyle(PinKeyStyle())
    }

    /// 80 where it fits; a small screen gets smaller keys rather than a keypad that runs off its foot
    private var keySide: CGFloat {
        guard viewport.height > 0 else { return Metrics.key }
        let byHeight = (viewport.height - Metrics.reserved - 3 * SharedStyle.Space.x16) / 4
        let byWidth = (viewport.width - 2 * SharedStyle.Space.x16 - 2 * Metrics.keyGap) / 3
        return max(Metrics.leastKey, min(Metrics.key, byHeight, byWidth))
    }
}

/// A key of the PIN pad: a pale circle that darkens under the finger.
private struct PinKeyStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(Circle().fill(configuration.isPressed ? Color(.systemFill) : Color(.tertiarySystemFill)))
            .contentShape(Circle())
    }
}

/// Digits and Delete from a hardware keyboard: the iPad's and the Mac's.
private struct PinHardwareKeys: View {
    let onDigit: (String) -> Void
    let onDelete: () -> Void
    @FocusState private var isFocused: Bool

    var body: some View {
        Color.clear
            .focusable()
            .focusEffectDisabled()
            .focused($isFocused)
            .onAppear { isFocused = true }
            .onKeyPress(phases: .down) { press in
                if press.key == .delete {
                    onDelete()
                    return .handled
                }
                let typed = press.characters
                guard typed.count == 1, let first = typed.first, first.isASCII, first.isNumber else { return .ignored }
                onDigit(typed)
                return .handled
            }
            .accessibilityHidden(true)
    }
}
