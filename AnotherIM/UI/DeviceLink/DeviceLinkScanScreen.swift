import SwiftUI
import UIKit

/// "Sign in with a QR code", a screen of the sign-in: scan the code a signed-in device shows (its account's
/// page, Link a device), or paste the link it stands for, and sign in with it. An invitation is told apart and
/// named. On success `onSignedIn` hears of the account.
struct DeviceLinkScanScreen: View {
    @StateObject private var model: DeviceLinkScanModel
    @State private var pasted = ""
    @FocusState private var pasteFocused: Bool
    private let onSignedIn: (BareJID) -> Void

    init(env: AppEnvironment, onSignedIn: @escaping (BareJID) -> Void = { _ in }) {
        _model = StateObject(wrappedValue: DeviceLinkScanModel(env: env))
        self.onSignedIn = onSignedIn
    }

    var body: some View {
        KitForm {
            Section {
                scanner
                    .frame(maxWidth: .infinity)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            } header: {
                Text(String(
                    localized: "SignIn.qr.how",
                    defaultValue: "On a device where you are signed in, open the account and choose Link a device. Then scan the code it shows, or paste its link."
                ))
                .font(SharedStyle.Fonts.subheadline)
                .foregroundStyle(SharedStyle.Colors.Text.sub)
                .textCase(nil)
                .padding(.bottom, SharedStyle.Space.x8)
            }

            KitSection(title: String(localized: "SignIn.qr.paste", defaultValue: "Or paste the link")) {
                HStack(spacing: SharedStyle.Space.x8) {
                    TextField(text: $pasted, prompt: Text(verbatim: "xmpp:…")) {
                        Text(String(localized: "SignIn.qr.paste", defaultValue: "Or paste the link"))
                    }
                    .textContentType(.URL)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.go)
                    .focused($pasteFocused)
                    .onSubmit(use)
                    .disabled(model.busy)
                    Button(String(localized: "SignIn.qr.use", defaultValue: "Use"), action: use)
                        .buttonStyle(.borderless)
                        .fontWeight(.semibold)
                        .disabled(model.busy || pasted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }

            if model.busy || model.notice != nil || model.error != nil {
                Section {} header: {
                    VStack(alignment: .leading, spacing: SharedStyle.Space.x4) {
                        if model.busy {
                            Text(String(localized: "DeviceLinkScan.busy", defaultValue: "Signing in…"))
                        }
                        if let notice = model.notice {
                            Text(notice)
                        }
                        if let error = model.error {
                            Text(error)
                                .foregroundStyle(SharedStyle.Colors.Status.red)
                        }
                    }
                    .font(SharedStyle.Fonts.sectionNote)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                    .textCase(nil)
                }
            }
        }
        .tint(SharedStyle.Colors.Elements.active)
        .signInScreenChrome(String(localized: "SignIn.way.qr", defaultValue: "Sign in with a QR code"), backHidden: model.busy)
        .scrollDismissesKeyboard(.interactively)
        .task {
            await model.requestCamera()
        }
        .onDisappear {
            model.stop()
        }
        .onChange(of: model.signedIn) { _, signedIn in
            if let signedIn {
                onSignedIn(signedIn)
            }
        }
    }

    private func use() {
        pasteFocused = false
        model.submit(pasted)
    }

    private var scanner: some View {
        ZStack {
            Color.black
            switch model.camera {
            case .authorized:
                QRScannerView(session: model.session, isPaused: model.busy) { code in
                    model.scanned(code)
                }
                RoundedRectangle(cornerRadius: SharedStyle.Radius.medium, style: .continuous)
                    .stroke(Color.white.opacity(0.8), lineWidth: 2)
                    .padding(SharedStyle.Space.x32)
                if model.busy {
                    Color.black.opacity(0.5)
                    ProgressView()
                        .tint(.white)
                }

            case .asking:
                ProgressView()
                    .tint(.white)

            case .denied:
                noCamera(String(
                    localized: "DeviceLinkScan.camera.denied",
                    defaultValue: "Camera access is off for another.im. Allow it in Settings, or paste the code below."
                )) {
                    Button(String(localized: "DeviceLinkScan.camera.settings", defaultValue: "Open Settings")) {
                        if let url = UIApplication.settingsURL(pane: .camera) {
                            UIApplication.shared.open(url)
                        }
                    }
                    .font(SharedStyle.Fonts.subheadline.weight(.semibold))
                    .buttonStyle(.borderless)
                    .tint(.white)
                    .frame(minHeight: SharedStyle.Size.hitTarget)
                }

            case .unavailable:
                noCamera(String(localized: "DeviceLinkScan.camera.none", defaultValue: "No camera here. Paste the code below.")) { EmptyView() }
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: SharedStyle.Radius.medium, style: .continuous))
        .frame(maxWidth: 320)
    }

    private func noCamera<Action: View>(_ words: String, @ViewBuilder action: () -> Action) -> some View {
        VStack(spacing: SharedStyle.Space.x12) {
            Image(systemName: "camera.slash")
                .font(SharedStyle.Fonts.largeTitle)
                .foregroundStyle(.white)
            Text(words)
                .font(SharedStyle.Fonts.subheadline)
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .padding(.horizontal, SharedStyle.Space.x16)
            action()
        }
    }
}
