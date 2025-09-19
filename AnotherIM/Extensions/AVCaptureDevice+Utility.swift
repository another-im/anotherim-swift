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
    
    func setZoomFactor(_ factor: CGFloat) throws {
        try lockForConfiguration()
        defer { unlockForConfiguration() }

        let clamped = max(min(factor, maxAvailableVideoZoomFactor), minAvailableVideoZoomFactor)
        videoZoomFactor = clamped
    }
    
    func configureDefaults() throws {
        try lockForConfiguration()
        defer { unlockForConfiguration() }

        if isFocusModeSupported(.continuousAutoFocus) {
            focusMode = .continuousAutoFocus
        }

        if isExposureModeSupported(.continuousAutoExposure) {
            exposureMode = .continuousAutoExposure
        }

        if isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) {
            whiteBalanceMode = .continuousAutoWhiteBalance
        }
    }
}
