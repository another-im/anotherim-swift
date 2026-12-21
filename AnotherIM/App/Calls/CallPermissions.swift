import AVFoundation

/// The microphone a call needs and the camera turned on in it, each asked for when it is needed.
@MainActor
enum CallPermissions {
    static func microphone() async -> Bool {
        switch AVAudioApplication.shared.recordPermission {
        case .granted:
            true

        case .undetermined:
            await AVAudioApplication.requestRecordPermission()

        default:
            false
        }
    }

    /// nil when it may be used
    static func camera() async -> CallCameraRefusal? {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            nil

        case .notDetermined:
            await AVCaptureDevice.requestAccess(for: .video) ? nil : .permission

        case .restricted:
            .restricted

        default:
            .permission
        }
    }
}
