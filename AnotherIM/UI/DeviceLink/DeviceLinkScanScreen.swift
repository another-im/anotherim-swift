import SwiftUI
import UIKit

/// Sign in with a QR code, a screen of the sign-in (web's views/signin-qr.ts) under the sign-in's own bar: how, the
/// camera to scan the code a signed-in device shows (its account page, Link a device), or its link pasted, then Use.
/// An invitation is told apart and named and kept for the sign-in to come (`XMPPLinkInbox`); on success `onSignedIn`
/// hears of the account.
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
        Form {
            KitSection(note: String(
                localized: "SignIn.qr.how",
                defaultValue: "On a device where you are signed in, open the account and choose Link a device. Then scan the code it shows, or paste its link."
            )) {
                scanner
                    .frame(maxWidth: .infinity)
                    .listRowInsets(EdgeInsets(top: SharedStyle.Space.x12, leading: SharedStyle.Space.x16, bottom: SharedStyle.Space.x12, trailing: SharedStyle.Space.x16))
            }
            Section {
                HStack(spacing: SharedStyle.Space.x8) {
                    TextField(text: $pasted, prompt: Text(verbatim: "xmpp:…")) {
                        Text(String(localized: "SignIn.qr.paste", defaultValue: "Or paste the link"))
                    }
                    .font(SharedStyle.Fonts.body)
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
                        .font(SharedStyle.Fonts.body.weight(.semibold))
                        .foregroundStyle(SharedStyle.Colors.Elements.active)
                        .disabled(model.busy || pasted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            } header: {
                KitSectionTitle(text: String(localized: "SignIn.qr.paste", defaultValue: "Or paste the link"))
            } footer: {
                VStack(alignment: .leading, spacing: SharedStyle.Space.x4) {
                    if model.busy {
                        KitSectionNote(text: String(localized: "DeviceLinkScan.busy", defaultValue: "Signing in…"))
                    }
                    if let notice = model.notice {
                        KitSectionNote(text: notice)
                    }
                    if let error = model.error {
                        KitSectionNote(text: error, isProblem: true)
                    }
                }
            }
        }
        .signInScreenChrome(String(localized: "SignIn.way.qr", defaultValue: "Sign in with a QR code"), backHidden: model.busy)
        .scrollDismissesKeyboard(.interactively)
        .task { await model.requestCamera() }
        .onDisappear { model.stop() }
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

    @ViewBuilder
    private var scanner: some View {
        ZStack {
            RoundedRectangle(cornerRadius: SharedStyle.Radius.medium, style: .continuous)
                .fill(Color.black)
            switch model.camera {
            case .authorized:
                QRScannerView(session: model.session, isPaused: model.busy) { code in
                    model.scanned(code)
                }
                .clipShape(RoundedRectangle(cornerRadius: SharedStyle.Radius.medium, style: .continuous))
                RoundedRectangle(cornerRadius: SharedStyle.Radius.medium, style: .continuous)
                    .stroke(Color.white.opacity(0.8), lineWidth: 2)
                    .padding(SharedStyle.Space.x32)
                if model.busy {
                    Color.black.opacity(0.5)
                    ProgressView()
                        .tint(Color.white)
                }

            case .asking:
                ProgressView()
                    .tint(Color.white)

            case .denied:
                cameraNote(String(
                    localized: "DeviceLinkScan.camera.denied",
                    defaultValue: "Camera access is off for another.im. Allow it in Settings, or paste the code below."
                )) {
                    Button(String(localized: "DeviceLinkScan.camera.settings", defaultValue: "Open Settings")) {
                        if let url = UIApplication.settingsURL(pane: .camera) {
                            UIApplication.shared.open(url)
                        }
                    }
                    .buttonStyle(.kitSecondary)
                    .fixedSize()
                }

            case .unavailable:
                cameraNote(String(localized: "DeviceLinkScan.camera.none", defaultValue: "No camera here. Paste the code below.")) {
                    EmptyView()
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .frame(maxWidth: 320)
    }

    private func cameraNote(_ text: String, @ViewBuilder action: () -> some View) -> some View {
        VStack(spacing: SharedStyle.Space.x12) {
            Image(systemName: "camera.slash")
                .font(SharedStyle.Fonts.largeTitle)
                .foregroundStyle(Color.white)
                .accessibilityHidden(true)
            Text(text)
                .font(SharedStyle.Fonts.subheadline)
                .foregroundStyle(Color.white)
                .multilineTextAlignment(.center)
            action()
        }
        .padding(.horizontal, SharedStyle.Space.x16)
    }
}
