import Foundation
import WebRTC

extension RTCCameraVideoCapturer {
    func startCaptureAsync(device: AVCaptureDevice, format: AVCaptureDevice.Format, fps: Int) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            startCapture(with: device, format: format, fps: fps) { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: ())
                }
            }
        }
    }
}
