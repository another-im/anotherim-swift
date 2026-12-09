import LocalAuthentication
import SwiftUI

/// The app's lock is the phone's own (`DeviceLockModel`): Face ID, Touch ID or the passcode, the system's sheet
/// up by itself once each time the app comes to the front, the button asking again. Setup says why it is asked
/// and, when the store was found unencrypted at this start (`StorageNotices`), that and what is lost; the locked
/// screen offers Start over behind "Can't unlock?". Over everything: the system's thick material, no bar.
struct DeviceLockScreen: View {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var model: DeviceLockModel
    @ObservedObject private var notices: StorageNotices
    @State private var confirmingReset = false

    init(model: DeviceLockModel, notices: StorageNotices) {
        _model = StateObject(wrappedValue: model)
        self.notices = notices
    }

    var body: some View {
        LockScreenFrame {
            VStack(spacing: SharedStyle.Space.x16) {
                Image(systemName: model.symbolName)
                    .font(SharedStyle.Fonts.largeTitle)
                    .imageScale(.large)
                    .foregroundStyle(SharedStyle.Colors.Elements.active)
                    .padding(.bottom, SharedStyle.Space.x4)
                    .accessibilityHidden(true)

                Text(model.title)
                    .font(SharedStyle.Fonts.title2.weight(.semibold))
                    .foregroundStyle(SharedStyle.Colors.Text.main)
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)

                if let subtitle = model.subtitle {
                    Text(subtitle)
                        .font(SharedStyle.Fonts.body)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                        .multilineTextAlignment(.center)
                }

                if model.mode == .setup, notices.foundPlaintext {
                    LockNotice(text: StorageNotices.foundPlaintextText, systemImage: "exclamationmark.shield", tint: SharedStyle.Colors.Status.orange)
                }

                if let message = model.message {
                    LockNotice(text: message, systemImage: "exclamationmark.triangle", tint: SharedStyle.Colors.Status.red)
                }

                if let notice = model.splittingNotice {
                    VStack(spacing: SharedStyle.Space.x8) {
                        ProgressView()
                        Text(notice)
                            .font(SharedStyle.Fonts.subheadline)
                            .foregroundStyle(SharedStyle.Colors.Text.main)
                            .multilineTextAlignment(.center)
                    }
                }

                VStack(spacing: SharedStyle.Space.x8) {
                    Button {
                        Task { await model.run() }
                    } label: {
                        SignInButtonLabel(title: model.buttonTitle, isWorking: model.isBusy)
                    }
                    .buttonStyle(.kitPrimary)
                    .disabled(model.isBusy)
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("deviceLock.unlock")

                    if model.mode == .unlock {
                        Button(String(localized: "DeviceLock.reset", defaultValue: "Can’t unlock?")) {
                            confirmingReset = true
                        }
                        .buttonStyle(.borderless)
                        .font(SharedStyle.Fonts.subheadline)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                        .frame(minHeight: SharedStyle.Size.hitTarget)
                        .disabled(model.isBusy)
                    }
                }
                .padding(.top, SharedStyle.Space.x12)
            }
        }
        .confirmationDialog(
            String(localized: "DeviceLock.reset.title", defaultValue: "Start over?"),
            isPresented: $confirmingReset,
            titleVisibility: .visible
        ) {
            Button(String(localized: "PinCode.reset.confirm", defaultValue: "Delete everything on this phone"), role: .destructive) {
                Task { await model.resetStore() }
            }
        } message: {
            Text(String(
                localized: "DeviceLock.reset.message",
                defaultValue: "If this iPhone can no longer open your messages, starting over deletes them and every account here. The accounts stay on their servers and can be signed in to again"
            ))
        }
        .task {
            guard scenePhase == .active else { return }
            await model.promptOnce()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { await model.promptOnce() }
            } else if phase == .background {
                model.resign()
            }
        }
    }
}

/// The lock's ground and column: the thick material over the whole window, the content centred in a column of
/// the sign-in's width, scrolled when the text is too large for the screen.
struct LockScreenFrame<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        ScrollView {
            content()
                .padding(.horizontal, SharedStyle.Space.x32)
                .padding(.vertical, SharedStyle.Space.x48)
                .frame(maxWidth: SignInColumn.width)
                .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .defaultScrollAnchor(.center)
        .background { Rectangle().fill(.thickMaterial).ignoresSafeArea() }
        .navigationBarBackButtonHidden()
    }
}

/// A line the lock has to say, on its colour's pale wash with its sign.
struct LockNotice: View {
    let text: String
    let systemImage: String
    let tint: Color

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: SharedStyle.Space.x8) {
            Image(systemName: systemImage)
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            Text(text)
                .foregroundStyle(SharedStyle.Colors.Text.main)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(SharedStyle.Fonts.subheadline)
        .padding(SharedStyle.Label.chip)
        .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: SharedStyle.Radius.medium, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}
