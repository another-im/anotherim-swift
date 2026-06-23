import AVFoundation

enum CallPermissions {
    static func check(video: Bool) async -> Bool {
        guard await microphone else { return false }
        guard video else { return true }
        return await camera
    }

    private static var microphone: Bool {
        get async {
            switch AVAudioApplication.shared.recordPermission {
            case .granted:
                return true

            case .undetermined:
                return await withCheckedContinuation { continuation in
                    AVAudioApplication.requestRecordPermission { granted in
                        continuation.resume(returning: granted)
                    }
                }

            default:
                return false
            }
        }
    }

    private static var camera: Bool {
        get async {
            switch AVCaptureDevice.authorizationStatus(for: .video) {
            case .authorized:
                return true

            case .notDetermined:
                return await AVCaptureDevice.requestAccess(for: .video)

            default:
                return false
            }
        }
    }
}
