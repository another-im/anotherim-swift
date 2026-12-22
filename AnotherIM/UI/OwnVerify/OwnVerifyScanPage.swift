import AVFoundation
import SwiftUI
import UIKit

/// The camera reading the code the other device shows; the first code read goes back and the page closes.
struct OwnVerifyScanPage: View {
    let onCode: @MainActor (String) -> Void

    @State private var session = QRScannerSession()
    @State private var access: AVAuthorizationStatus = AVCaptureDevice.authorizationStatus(for: .video)
    @State private var read = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            switch access {
            case .authorized:
                QRScannerView(session: session, isPaused: read) { code in
                    guard !read else { return }
                    read = true
                    onCode(code)
                }
                .ignoresSafeArea(edges: .bottom)
                RoundedRectangle(cornerRadius: SharedStyle.Radius.medium, style: .continuous)
                    .stroke(Color.white.opacity(0.8), lineWidth: 2)
                    .padding(SharedStyle.Space.x32)
                    .aspectRatio(1, contentMode: .fit)

            case .notDetermined:
                ProgressView()
                    .tint(.white)

            default:
                VStack(spacing: SharedStyle.Space.x12) {
                    Text(String(
                        localized: "OwnVerify.scan.noCamera",
                        defaultValue: "Camera access is off for another.im. Allow it in Settings, or paste the code instead"
                    ))
                    .font(SharedStyle.Fonts.subheadline)
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    Button(String(localized: "DeviceLinkScan.camera.settings", defaultValue: "Open Settings")) {
                        if let url = UIApplication.settingsURL(pane: .camera) {
                            UIApplication.shared.open(url)
                        }
                    }
                    .font(SharedStyle.Fonts.subheadline.weight(.semibold))
                    .buttonStyle(.borderless)
                    .tint(.white)
                }
                .padding(SharedStyle.Space.x32)
            }
        }
        .navigationTitle(String(localized: "OwnVerify.scan.title", defaultValue: "Scan the code"))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if access == .notDetermined {
                access = await AVCaptureDevice.requestAccess(for: .video) ? .authorized : .denied
            }
            if access == .authorized { session.start() }
        }
        .onDisappear { session.stop() }
    }
}
