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

extension RTCCameraVideoCapturer {
    static func format(
        for device: AVCaptureDevice,
        preferredWidth: Int32 = Int32.max,
        preferredHeight: Int32 = Int32.max,
        preferredOutputPixelFormat: FourCharCode
    ) -> AVCaptureDevice.Format? {
        var formats = RTCCameraVideoCapturer.supportedFormats(for: device)

        // trimm to fit in 720x480
        //        formats = formats.filter({ format -> Bool in
        //            let size = CMVideoFormatDescriptionGetDimensions(format.formatDescription);
        //            return !(max(size.width, size.height) > 720 || min(size.width, size.height) > 480);
        //        });

        formats = formats.sorted(by: { format1, format2 -> Bool in
            let size1 = CMVideoFormatDescriptionGetDimensions(format1.formatDescription)
            let size2 = CMVideoFormatDescriptionGetDimensions(format2.formatDescription)
            let diff1 = Int(abs(preferredWidth - size1.width)) + Int(abs(preferredHeight - size1.height))
            let diff2 = Int(abs(preferredWidth - size2.width)) + Int(abs(preferredHeight - size2.height))
            if diff1 == diff2 {
                if CMFormatDescriptionGetMediaSubType(format1.formatDescription) == preferredOutputPixelFormat {
                    return true
                }
                return false
            }
            return diff1 < diff2
        })
        return formats.first
    }

    static func fps(for format: AVCaptureDevice.Format) -> Int {
        let limit = 30.0
        var fps = 0.0

        for range in format.videoSupportedFrameRateRanges {
            fps = max(fps, range.maxFrameRate)
        }

        return Int(min(fps, limit))
    }
}
