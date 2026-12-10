import AVFoundation
import SwiftUI
import UIKit

/// An `AVCaptureSession` with a metadata output for QR codes, driven off the
/// main thread; the codes come back on the main queue.
final class QRScannerSession: @unchecked Sendable {
    let session = AVCaptureSession()
    let output = AVCaptureMetadataOutput()

    private let queue = DispatchQueue(label: "im.another.device-link-scanner")
    private var configured = false

    func start() {
        queue.async { [self] in
            configureIfNeeded()
            guard configured, !session.isRunning else { return }
            session.startRunning()
        }
    }

    func stop() {
        queue.async { [self] in
            if session.isRunning {
                session.stopRunning()
            }
        }
    }

    private func configureIfNeeded() {
        guard !configured else { return }
        session.beginConfiguration()
        defer {
            session.commitConfiguration()
        }
        guard
            let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
                ?? AVCaptureDevice.default(for: .video),
            let input = try? AVCaptureDeviceInput(device: device),
            session.canAddInput(input),
            session.canAddOutput(output)
        else {
            return
        }
        session.addInput(input)
        session.addOutput(output)
        if output.availableMetadataObjectTypes.contains(.qr) {
            output.metadataObjectTypes = [.qr]
        }
        configured = true
    }
}

struct QRScannerView: UIViewRepresentable {
    let session: QRScannerSession
    let isPaused: Bool
    let onCode: @MainActor (String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onCode: onCode)
    }

    func makeUIView(context: Context) -> QRScannerPreviewView {
        let view = QRScannerPreviewView()
        view.previewLayer.session = session.session
        view.previewLayer.videoGravity = .resizeAspectFill
        session.output.setMetadataObjectsDelegate(context.coordinator, queue: .main)
        return view
    }

    func updateUIView(_ uiView: QRScannerPreviewView, context: Context) {
        uiView.previewLayer.session = session.session
        context.coordinator.isPaused = isPaused
    }

    /// Called on the main queue (`setMetadataObjectsDelegate(_:queue: .main)`).
    /// The delegate method is nonisolated, as the protocol is; it reads the
    /// codes' strings (Sendable) there and hands only those to the main actor.
    @MainActor
    final class Coordinator: NSObject, AVCaptureMetadataOutputObjectsDelegate {
        private let onCode: @MainActor (String) -> Void
        var isPaused = false
        private var lastValue: String?

        init(onCode: @escaping @MainActor (String) -> Void) {
            self.onCode = onCode
        }

        nonisolated func metadataOutput(
            _: AVCaptureMetadataOutput,
            didOutput metadataObjects: [AVMetadataObject],
            from _: AVCaptureConnection
        ) {
            let values: [String] = metadataObjects.compactMap { object in
                guard let code = object as? AVMetadataMachineReadableCodeObject,
                      code.type == .qr,
                      let value = code.stringValue, !value.isEmpty
                else {
                    return nil
                }
                return value
            }
            guard !values.isEmpty else { return }
            MainActor.assumeIsolated {
                self.deliver(values)
            }
        }

        private func deliver(_ values: [String]) {
            guard !isPaused else { return }
            for value in values where value != lastValue {
                lastValue = value
                onCode(value)
                return
            }
        }
    }
}

final class QRScannerPreviewView: UIView {
    let previewLayer = AVCaptureVideoPreviewLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        layer.addSublayer(previewLayer)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        nil
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        previewLayer.frame = bounds
    }
}
