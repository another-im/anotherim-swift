import AVFoundation

/// Our camera let run while the app is away in the system's picture in picture: asked for on the capture session
/// before it starts (iOS 18 gives it to an app with the voip background mode), and the system taking it heard
/// (picture in picture put aside, the phone locked), so the peer can be told the video is paused.
final class CameraMultitasking {
    /// the session may use the camera while the app is away
    let isEnabled: Bool
    private var observers: [any NSObjectProtocol] = []

    /// `changed` hears whether another app took the camera
    init(session: AVCaptureSession, changed: @escaping @Sendable (_ takenByAnotherApp: Bool) -> Void) {
        isEnabled = Self.enable(session)
        observers = [AVCaptureSession.wasInterruptedNotification, AVCaptureSession.interruptionEndedNotification].map {
            NotificationCenter.default.addObserver(forName: $0, object: session, queue: nil) { note in
                changed(Self.takenByAnotherApp(note))
            }
        }
    }

    static func takenByAnotherApp(_ note: Notification) -> Bool {
        guard note.name == AVCaptureSession.wasInterruptedNotification,
              let raw = note.userInfo?[AVCaptureSessionInterruptionReasonKey] as? Int
        else { return false }
        return AVCaptureSession.InterruptionReason(rawValue: raw) == .videoDeviceInUseByAnotherClient
    }

    deinit {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    private static func enable(_ session: AVCaptureSession) -> Bool {
        #if targetEnvironment(macCatalyst)
            return false
        #else
            guard session.isMultitaskingCameraAccessSupported else { return false }
            session.isMultitaskingCameraAccessEnabled = true
            return session.isMultitaskingCameraAccessEnabled
        #endif
    }
}
