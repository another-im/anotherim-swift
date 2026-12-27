import AVFoundation
import SwiftUI
import UIKit

/// The camera reading the code the other side shows; the first code read goes back and the page closes.
struct VerifyScanPage: View {
    let onCode: @MainActor (String) -> Void

    @State private var session = QRScannerSession()
    @State private var access: AVAuthorizationStatus
    @State private var read = false
    private let hasCamera: Bool

    init(onCode: @escaping @MainActor (String) -> Void) {
        self.onCode = onCode
        hasCamera = AVCaptureDevice.default(for: .video) != nil
        _access = State(initialValue: hasCamera ? AVCaptureDevice.authorizationStatus(for: .video) : .denied)
    }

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
                noCamera
            }
        }
        .navigationTitle(String(localized: "OwnVerify.scan.title", defaultValue: "Scan the code"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.black, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .task {
            if access == .notDetermined {
                access = await AVCaptureDevice.requestAccess(for: .video) ? .authorized : .denied
            }
            if access == .authorized { session.start() }
        }
        .onDisappear { session.stop() }
    }

    @ViewBuilder private var noCamera: some View {
        VStack(spacing: SharedStyle.Space.x12) {
            Text(hasCamera
                ? String(
                    localized: "OwnVerify.scan.noCamera",
                    defaultValue: "Camera access is off for another.im. Allow it in Settings, or paste the code instead"
                )
                : String(localized: "Omemo.verify.noCamera", defaultValue: "No camera here. Paste the code instead"))
                .font(SharedStyle.Fonts.subheadline)
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
            if hasCamera {
                Button(String(localized: "DeviceLinkScan.camera.settings", defaultValue: "Open Settings")) {
                    if let url = UIApplication.settingsURL(pane: .camera) {
                        UIApplication.shared.open(url)
                    }
                }
                .font(SharedStyle.Fonts.subheadline.weight(.semibold))
                .buttonStyle(.borderless)
                .tint(.white)
            }
        }
        .padding(SharedStyle.Space.x32)
    }
}
