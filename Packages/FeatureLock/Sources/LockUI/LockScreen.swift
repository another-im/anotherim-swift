import AnotherDesign
import AnotherModels
import AnotherModelsFixtures
import LockCore
import SwiftUI

/// The PIN gate: setting the PIN up (typed twice) or unlocking, with Face ID
/// or Touch ID offered once by itself and on a button. The PIN is the
/// system's secure field with the number pad; six digits send it.
public struct LockScreen: View {
    @State private var model: LockModel
    @State private var confirmingReset = false
    @State private var text = ""
    @FocusState private var fieldFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(model: LockModel) {
        _model = State(initialValue: model)
    }

    public var body: some View {
        VStack(spacing: Space.large) {
            Spacer()
            Image(systemName: "lock.fill")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            VStack(spacing: Space.small) {
                title
                    .font(.title2.bold())
                    .accessibilityAddTraits(.isHeader)
                message
                    .font(.subheadline)
                    .foregroundStyle(model.problem == nil ? Color.secondary : Color.negative)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .multilineTextAlignment(.center)
            field
            if let biometry = model.biometry {
                Button {
                    Task { await model.unlockWithBiometry() }
                } label: {
                    Label {
                        biometryTitle(biometry)
                    } icon: {
                        Image(systemName: biometrySymbol(biometry))
                    }
                }
                .buttonStyle(.bordered)
                .disabled(model.isBusy)
                .accessibilityIdentifier("lock.biometry")
            }
            Spacer()
            if model.mode == .unlock {
                Button {
                    confirmingReset = true
                } label: {
                    Text("Forgot PIN?", bundle: .module)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .disabled(model.isBusy)
                .accessibilityIdentifier("lock.forgot")
            }
        }
        .padding(Space.large)
        .frame(maxWidth: 420)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .tint(.accent)
        .overlay {
            if model.isSplitting {
                splitting
            }
        }
        .sensoryFeedback(.error, trigger: model.refusals)
        .confirmationDialog(
            Text("Start over without the PIN?", bundle: .module),
            isPresented: $confirmingReset,
            titleVisibility: .visible
        ) {
            Button(role: .destructive) {
                Task { await model.reset() }
            } label: {
                Text("Delete everything on this device", bundle: .module)
            }
        } message: {
            Text(
                "Without the PIN this device's messages and keys cannot be opened. Starting over deletes them and every account here; the accounts stay on their servers and can be signed in to again.",
                bundle: .module
            )
        }
        .task {
            if model.mode == .unlock {
                await model.promptBiometryOnce()
            }
            fieldFocused = true
        }
    }

    private var field: some View {
        let shakes = !reduceMotion
        // The field's own text, kept in step with the model both ways: a
        // binding straight to the model misses a PIN the model clears in
        // the same frame the sixth digit came in.
        return SecureField(text: $text, prompt: Text("PIN", bundle: .module)) {
            Text("PIN", bundle: .module)
        }
        #if os(iOS)
        .keyboardType(.numberPad)
        #endif
        .textFieldStyle(.roundedBorder)
        .font(.title2.monospacedDigit())
        .multilineTextAlignment(.center)
        .frame(maxWidth: 220)
        .focused($fieldFocused)
        .overlay(alignment: .trailing) {
            if model.isBusy {
                ProgressView()
                    .controlSize(.small)
                    .padding(.trailing, Space.small)
            }
        }
        .keyframeAnimator(initialValue: 0.0, trigger: model.refusals) { content, offset in
            content.offset(x: shakes ? offset : 0)
        } keyframes: { _ in
            KeyframeTrack {
                LinearKeyframe(-10, duration: 0.06)
                LinearKeyframe(10, duration: 0.08)
                LinearKeyframe(-6, duration: 0.08)
                LinearKeyframe(0, duration: 0.06)
            }
        }
        .onChange(of: text) { _, typed in
            model.type(typed)
            if model.pin != typed { text = model.pin }
        }
        .onChange(of: model.pin) { _, pin in
            if text != pin { text = pin }
        }
        .accessibilityIdentifier("lock.pin")
    }

    private var title: Text {
        switch model.prompt {
        case .enter: Text("Enter your PIN", bundle: .module)
        case .create: Text("Create a PIN", bundle: .module)
        case .confirm: Text("Repeat the PIN", bundle: .module)
        }
    }

    private var message: Text {
        switch model.problem {
        case nil:
            switch model.prompt {
            case .enter: Text("Your messages on this device are locked.", bundle: .module)
            case .create: Text("Six digits that open your messages on this device.", bundle: .module)
            case .confirm: Text("Type the same six digits again.", bundle: .module)
            }

        case .wrongPin: Text("Wrong PIN.", bundle: .module)
        case .mismatch: Text("The PINs did not match. Start again.", bundle: .module)
        case .weak(.predictable): Text("Please choose a less predictable PIN.", bundle: .module)
        case .weak(.digits): Text("The PIN may contain digits only.", bundle: .module)
        case .weak(.length): Text("The PIN must be six digits long.", bundle: .module)
        case .wait(let seconds): Text("Too many wrong PINs. Try again in \(Self.duration(seconds)).", bundle: .module)
        case .other(let text): Text(verbatim: text)
        }
    }

    private static func duration(_ seconds: Int) -> String {
        Duration.seconds(seconds).formatted(.units(allowed: [.minutes, .seconds], width: .wide))
    }

    /// A store from before the two tiers is being re-encrypted.
    private var splitting: some View {
        VStack(spacing: Space.medium) {
            ProgressView()
            Text("Updating your vault… Your messages get a key of their own, which only you can open.", bundle: .module)
                .font(.subheadline)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(Space.large)
        .anotherGlass(in: .rect(cornerRadius: 20))
        .padding(.horizontal, 32)
    }

    private func biometryTitle(_ biometry: Biometry) -> Text {
        switch biometry {
        case .faceID: Text("Use Face ID", bundle: .module)
        case .touchID: Text("Use Touch ID", bundle: .module)
        case .opticID: Text("Use Optic ID", bundle: .module)
        }
    }

    private func biometrySymbol(_ biometry: Biometry) -> String {
        switch biometry {
        case .faceID: "faceid"
        case .touchID: "touchid"
        case .opticID: "opticid"
        }
    }
}

#Preview("Unlock") {
    LockScreen(model: LockModel(mode: .unlock, client: .fixture()))
}

#Preview("Set up, dark, large type") {
    LockScreen(model: LockModel(mode: .setUp, client: .fixture()))
        .preferredColorScheme(.dark)
        .dynamicTypeSize(.accessibility2)
}
