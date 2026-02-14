import AVFoundation
import SwiftfulRouting

enum CallPermissions {
    // MARK: - Microphone
    static var isMicrophoneGranted: Bool {
        get async {
            switch AVAudioApplication.shared.recordPermission {
            case .granted:
                return true

            case .undetermined:
                return await CallPermissions.requestMicrophoneAccess

            default:
                return false
            }
        }
    }

    static var requestMicrophoneAccess: Bool {
        get async {
            await withCheckedContinuation { continuation in
                AVAudioApplication.requestRecordPermission { granted in
                    continuation.resume(returning: granted)
                }
            }
        }
    }

    // MARK: - Camera
    static var isCameraGranted: Bool {
        get async {
            switch AVCaptureDevice.authorizationStatus(for: .video) {
            case .authorized:
                return true

            case .notDetermined:
                return await CallPermissions.requestCameraAccess

            default:
                return false
            }
        }
    }

    static var requestCameraAccess: Bool {
        get async {
            await withCheckedContinuation { continuation in
                AVCaptureDevice.requestAccess(for: .video) { granted in
                    continuation.resume(returning: granted)
                }
            }
        }
    }

    static func showSettingsAlert(router: AnyRouter, isVideo: Bool) {
        print(isVideo)
        router.dismissAlert()
    }
}
