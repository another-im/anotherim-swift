import AVFoundation
import SwiftUI
import UIKit

/// Keys checked by QR code, as Conversations does (anotherim-js
/// verify-keys.ts): this device's key as a code for them to scan, and
/// theirs read off the camera, or pasted where there is none. A scanned
/// key that matches one of the contact's devices is set Verified; nothing
/// else is touched. The next page of the keys' modal.
struct OMEMOVerifyKeysScreen: View {
    @ObservedObject var model: OMEMODevicesModel
    @State private var camera: Camera = .asking
    @State private var pasted = ""
    @State private var result: String?
    /// Made once with the page, not with each redraw.
    @State private var session = QRScannerSession()

    enum Camera {
        case asking
        case authorized
        case denied
        case unavailable
    }

    var body: some View {
        Form {
            SharedSection {
                ownCode
            } header: {
                Text(String(localized: "Omemo.verify.show", defaultValue: "Show this to them"))
            } footer: {
                Text(String(localized: "Omemo.verify.showNote", defaultValue: "Scanning it on their device marks this device trusted there"))
            }

            SharedSection {
                scanner
                    .frame(maxWidth: .infinity)
                    .frame(height: 260)
                    .listRowInsets(EdgeInsets())
                HStack {
                    TextField(text: $pasted, prompt: Text(verbatim: "xmpp:…?omemo-sid-…")) {
                        Text(String(localized: "Omemo.verify.paste", defaultValue: "The code as text"))
                    }
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onSubmit { verify(pasted) }
                    Button(String(localized: "Omemo.verify.verify", defaultValue: "Verify")) { verify(pasted) }
                        .buttonStyle(.borderless)
                        .disabled(pasted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            } header: {
                Text(String(localized: "Omemo.verify.scan", defaultValue: "Scan theirs"))
            } footer: {
                if let result {
                    Text(result)
                }
            }
        }
        .sharedPageBar(title: String(localized: "Omemo.verify.title", defaultValue: "Verify keys"))
        .task { await requestCamera() }
        .onDisappear { session.stop() }
    }

    @ViewBuilder private var ownCode: some View {
        if model.ownDeviceID != 0, !model.ownFingerprint.isEmpty,
           let image = QRCodeImage.make(OMEMOKeyCode.uri(jid: model.owner.rawValue, device: model.ownDeviceID, fingerprint: model.ownFingerprint)) {
            Image(uiImage: image)
                .interpolation(.none)
                .resizable()
                .scaledToFit()
                .padding(SharedStyle.Space.x16)
                .background(Color.white, in: RoundedRectangle(cornerRadius: SharedStyle.CornerRadius.default))
                .frame(maxWidth: 240)
                .frame(maxWidth: .infinity)
                .accessibilityLabel(String(localized: "Omemo.verify.show", defaultValue: "Show this to them"))
        } else {
            Text(String(localized: "Omemo.devices.ownPending", defaultValue: "Gets its key once the account connects"))
                .foregroundStyle(SharedStyle.Colors.Text.sub)
        }
    }

    @ViewBuilder private var scanner: some View {
        ZStack {
            SharedStyle.Colors.Shape.black
            switch camera {
            case .authorized:
                QRScannerView(session: session, isPaused: false) { verify($0) }
                RoundedRectangle(cornerRadius: SharedStyle.CornerRadius.default)
                    .stroke(SharedStyle.Colors.Shape.white.opacity(0.8), lineWidth: 2)
                    .padding(SharedStyle.Space.x32)

            case .asking:
                ProgressView()
                    .tint(SharedStyle.Colors.Text.white)

            case .denied, .unavailable:
                Text(camera == .denied
                    ? String(localized: "Omemo.verify.denied", defaultValue: "Camera access is off for another.im. Allow it in Settings, or paste the code below")
                    : String(localized: "Omemo.verify.noCamera", defaultValue: "No camera here. Paste the code instead"))
                    .font(SharedStyle.Fonts.subheadline)
                    .foregroundStyle(SharedStyle.Colors.Text.white)
                    .multilineTextAlignment(.center)
                    .padding(SharedStyle.Space.x16)
            }
        }
    }

    private func requestCamera() async {
        guard camera == .asking else { return }
        guard AVCaptureDevice.default(for: .video) != nil else {
            camera = .unavailable
            return
        }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: camera = .authorized
        case .notDetermined: camera = await AVCaptureDevice.requestAccess(for: .video) ? .authorized : .denied
        default: camera = .denied
        }
        if camera == .authorized { session.start() }
    }

    /// A code's keys set Verified on the contact's matching devices (verify-keys.ts `verifyScanned`).
    private func verify(_ text: String) {
        guard let matched = OMEMOKeyCode.matches(text, contact: model.peer.rawValue, devices: model.devices) else {
            result = String(localized: "Omemo.verify.someoneElse", defaultValue: "That code belongs to someone else")
            return
        }
        guard !matched.isEmpty else {
            result = String(localized: "Omemo.verify.noMatch", defaultValue: "No key of theirs matches that code")
            return
        }
        Task {
            var taken = true
            for device in matched where device.level != .verified {
                if await !model.setLevel(device, .verified) { taken = false }
            }
            guard taken else {
                result = OMEMOChatWords.keyChanged
                return
            }
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            result = matched.count == 1
                ? String(localized: "Omemo.verify.oneDone", defaultValue: "1 key verified")
                : String(localized: "Omemo.verify.done", defaultValue: "\(matched.count) keys verified.")
        }
    }
}
