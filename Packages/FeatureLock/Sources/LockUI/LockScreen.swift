import AnotherDesign
import AnotherModels
import AnotherModelsFixtures
import LockCore
import SwiftUI

/// The gate over the pattern wallpaper. Without a PIN it is the app's mark
/// and one button, and the system's prompt (Face ID, Touch ID, the passcode,
/// the Mac's password) comes up by itself, as Signal's screen lock does.
/// With one -- or while a PIN is made -- six dots over the system's secure
/// field with the number pad; six digits send it.
public struct LockScreen: View {
    @State private var model: LockModel
    @State private var confirmingReset = false
    @State private var text = ""
    /// A wait after too many misses is running: the field takes nothing.
    @State private var waiting = false
    @FocusState private var fieldFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .title2) private var dotSize = 14.0
    @ScaledMetric(relativeTo: .largeTitle) private var markSize = 72.0
    private let onDone: () -> Void

    /// `onDone`: a change's new PIN is set (the sheet closes).
    public init(model: LockModel, onDone: @escaping () -> Void = {}) {
        _model = State(initialValue: model)
        self.onDone = onDone
    }

    public var body: some View {
        // Scrolls once large text no longer fits; centred while it does.
        GeometryReader { proxy in
            ScrollView {
                content.frame(minHeight: proxy.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background { WallpaperBackground(.pattern).ignoresSafeArea() }
        .tint(.accent)
        .overlay {
            if model.isSplitting {
                splitting
            }
        }
        .sensoryFeedback(.error, trigger: model.refusals)
        .onChange(of: model.refusals) {
            if let problem = problemMessage { AccessibilityNotification.Announcement(problem).post() }
        }
        .onChange(of: model.isDone) { _, done in
            if done { onDone() }
        }
        .task(id: model.problem) {
            guard case .wait(let seconds) = model.problem else { return }
            waiting = true
            try? await Task.sleep(for: .seconds(seconds))
            waiting = false
            fieldFocused = true
        }
        .confirmationDialog(
            Text("Start over?", bundle: .module),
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
                "Without the key that opens them, this device's messages and keys cannot be read. Starting over deletes them and every account here; the accounts stay on their servers and can be signed in to again.",
                bundle: .module
            )
        }
        .task {
            await model.promptOnce()
            if model.usesPin { fieldFocused = true }
        }
    }

    private var content: some View {
        VStack(spacing: Space.large) {
            Spacer()
            Image.logo
                .resizable()
                .scaledToFit()
                .frame(width: markSize, height: markSize)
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
            if model.usesPin {
                pinField
                if model.mode == .setUp {
                    // A device without a passcode: the PIN is offered, not forced.
                    Button {
                        Task { await model.openWithSystem() }
                    } label: {
                        Text("Not Now", bundle: .module)
                    }
                    .buttonStyle(.bordered)
                    .disabled(model.isBusy)
                    .accessibilityIdentifier("lock.skipPin")
                }
            } else {
                systemButton
            }
            Spacer()
            footer
        }
        .padding(Space.large)
        .frame(maxWidth: 420)
        .frame(maxWidth: .infinity)
    }

    /// The system's prompt again, after a cancel or a refusal.
    private var systemButton: some View {
        Button {
            Task { await model.openWithSystem() }
        } label: {
            Label {
                model.mode == .setUp ? Text("Continue", bundle: .module) : Text("Unlock", bundle: .module)
            } icon: {
                Image(systemName: symbol)
            }
            .frame(minWidth: 160)
        }
        .buttonStyle(.borderedProminent)
        .foregroundStyle(.onAccent)
        .controlSize(.large)
        .disabled(model.isBusy)
        .overlay(alignment: .trailing) {
            if model.isBusy {
                ProgressView().controlSize(.small).offset(x: 28)
            }
        }
        .accessibilityIdentifier("lock.unlock")
    }

    @ViewBuilder private var footer: some View {
        if model.mode == .unlock, model.usesPin || model.problem != nil {
            Button {
                confirmingReset = true
            } label: {
                model.usesPin ? Text("Forgot PIN?", bundle: .module) : Text("Start Over…", bundle: .module)
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .disabled(model.isBusy)
            .accessibilityIdentifier("lock.forgot")
        }
    }

    /// Six dots over the secure field, which keeps the keyboard, the
    /// number pad and VoiceOver; a tap on the dots brings the keyboard back.
    private var pinField: some View {
        let shakes = !reduceMotion
        // The field's own text, kept in step with the model both ways: a
        // binding straight to the model misses a PIN the model clears in
        // the same frame the sixth digit came in.
        return ZStack {
            SecureField(text: $text, prompt: Text("PIN", bundle: .module)) {
                Text("PIN", bundle: .module)
            }
            #if os(iOS)
            .keyboardType(.numberPad)
            #endif
            .textFieldStyle(.plain)
            .opacity(0.02)
            .focused($fieldFocused)
            .disabled(waiting)
            .onChange(of: text) { _, typed in
                model.type(typed)
                if model.pin != typed { text = model.pin }
            }
            .onChange(of: model.pin) { _, pin in
                if text != pin { text = pin }
            }
            .accessibilityIdentifier("lock.pin")
            HStack(spacing: Space.medium) {
                ForEach(0..<PinPolicy.length, id: \.self) { index in
                    Circle()
                        .fill(index < model.pin.count ? Color.primary : .clear)
                        .overlay(Circle().strokeBorder(Color.primary.opacity(0.6), lineWidth: 1.5))
                        .frame(width: dotSize, height: dotSize)
                }
            }
            .padding(.vertical, Space.medium)
            .contentShape(.rect)
            .onTapGesture { fieldFocused = true }
            .accessibilityHidden(true)
            .overlay(alignment: .trailing) {
                if model.isBusy {
                    ProgressView().controlSize(.small).offset(x: 32)
                }
            }
        }
        .fixedSize()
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
    }

    private var title: Text {
        switch (model.mode, model.usesPin, model.prompt) {
        case (.unlock, false, _): Text("another.im is locked", bundle: .module)
        case (.setUp, false, _): Text("Protect your messages", bundle: .module)
        case (_, _, .enter): Text("Enter your PIN", bundle: .module)
        case (.change, _, .create): Text("New PIN", bundle: .module)
        case (_, _, .create): Text("Create a PIN", bundle: .module)
        case (_, _, .confirm): Text("Repeat the PIN", bundle: .module)
        }
    }

    private var message: Text {
        if let problem = problemMessage { return Text(verbatim: problem) }
        switch (model.mode, model.usesPin, model.prompt) {
        case (.unlock, false, _):
            return Text("Your messages open with \(lockName).", bundle: .module)
        case (.setUp, false, _):
            return Text("Your messages on this device will open with \(lockName), and with nothing else.", bundle: .module)
        case (.setUp, true, .create):
            return Text("This device has no passcode, so a PIN is the only lock on your messages here.", bundle: .module)
        case (_, _, .enter):
            return Text("Your messages on this device are locked.", bundle: .module)
        case (_, _, .create):
            return Text("Six digits, asked for after \(lockName).", bundle: .module)
        case (_, _, .confirm):
            return Text("Type the same six digits again.", bundle: .module)
        }
    }

    /// What the system's prompt asks with, in words.
    private var lockName: String {
        switch model.biometry {
        case .faceID: String(localized: "Face ID", bundle: .module)
        case .touchID: String(localized: "Touch ID", bundle: .module)
        case .opticID: String(localized: "Optic ID", bundle: .module)
        case nil:
            #if os(macOS)
            String(localized: "your Mac's password", bundle: .module)
            #else
            String(localized: "your passcode", bundle: .module)
            #endif
        }
    }

    private var symbol: String {
        if model.mode == .setUp { return "lock.shield" }
        return switch model.biometry {
        case .faceID: "faceid"
        case .touchID: "touchid"
        case .opticID: "opticid"
        case nil: "lock.open"
        }
    }

    /// Why the last try did not open, which VoiceOver says too.
    private var problemMessage: String? {
        switch model.problem {
        case nil: nil
        case .wrongPin: String(localized: "Wrong PIN.", bundle: .module)
        case .mismatch: String(localized: "The PINs did not match. Start again.", bundle: .module)
        case .weak(.predictable): String(localized: "Please choose a less predictable PIN.", bundle: .module)
        case .weak(.digits): String(localized: "The PIN may contain digits only.", bundle: .module)
        case .weak(.length): String(localized: "The PIN must be six digits long.", bundle: .module)
        case .wait(let seconds): String(localized: "Too many wrong PINs. Try again in \(Self.duration(seconds)).", bundle: .module)
        case .other(let text): text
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
}

#Preview("Unlock") {
    LockScreen(model: LockModel(mode: .unlock, client: .fixture()))
}

#Preview("Unlock with a PIN, dark") {
    LockScreen(model: LockModel(mode: .unlock, client: .fixture(needsPin: true)))
        .preferredColorScheme(.dark)
}

#Preview("Set up without a passcode, large type") {
    LockScreen(model: LockModel(mode: .setUp, client: .fixture(biometry: nil, canAskForThePerson: false)))
        .dynamicTypeSize(.accessibility2)
}
