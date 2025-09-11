import AVFoundation.AVCaptureDevice

extension AVCaptureDevice {
    static func videoDevice(for position: Position) -> AVCaptureDevice? {
        let deviceTypes: [DeviceType] = [
            .builtInTripleCamera,
            .builtInDualWideCamera,
            .builtInDualCamera,
            .builtInTelephotoCamera,
            .builtInWideAngleCamera,
            .builtInUltraWideCamera
        ]
        
        let devices = DiscoverySession(
            deviceTypes: deviceTypes,
            mediaType: .video,
            position: position
        ).devices
        
        let device = devices.first(where: { $0.deviceType == .builtInTripleCamera })
        ?? devices.first(where: { $0.deviceType == .builtInDualWideCamera })
        ?? devices.first(where: { $0.deviceType == .builtInWideAngleCamera })
        ?? devices.first
        
        return device
    }
    
    func setZoomFactor(_ factor: CGFloat) async throws {
        try await withCheckedThrowingContinuation { continuation in
            do {
                try lockForConfiguration()
                defer { unlockForConfiguration() }

                let clamped = max(min(factor, maxAvailableVideoZoomFactor), minAvailableVideoZoomFactor)
                videoZoomFactor = clamped
                print("onLensSelected: clamped zoom factor to \(clamped)")
                continuation.resume()
            } catch {
                continuation.resume(throwing: error)
            }
        }
    }
}
