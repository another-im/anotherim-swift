import AVFoundation

struct CallPermissionResult: Equatable {
    let microphone: Bool
    let camera: Bool

    var granted: Bool {
        microphone && camera
    }
}

@MainActor
enum CallPermissions {
    static func check(video: Bool) async -> CallPermissionResult {
        let microphone = await microphone
        guard video else {
            return CallPermissionResult(microphone: microphone, camera: true)
        }
        guard microphone else {
            return CallPermissionResult(microphone: false, camera: false)
        }
        return CallPermissionResult(microphone: true, camera: await camera)
    }

    private static var microphone: Bool {
        get async {
            switch AVAudioApplication.shared.recordPermission {
            case .granted:
                true

            case .undetermined:
                await AVAudioApplication.requestRecordPermission()

            default:
                false
            }
        }
    }

    private static var camera: Bool {
        get async {
            switch AVCaptureDevice.authorizationStatus(for: .video) {
            case .authorized:
                true

            case .notDetermined:
                await AVCaptureDevice.requestAccess(for: .video)

            default:
                false
            }
        }
    }
}
