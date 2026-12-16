import AVFoundation

/// Our camera let run while the app is away in the system's picture in picture: asked for on the capture session
/// before it starts (iOS 18 gives it to an app with the voip background mode), and the system taking it heard
/// (picture in picture put aside, the phone locked), so the peer can be told the video is paused.
final class CameraMultitasking {
    /// the session may use the camera while the app is away
    let isEnabled: Bool
    private var observers: [any NSObjectProtocol] = []

    init(session: AVCaptureSession, changed: @escaping @Sendable () -> Void) {
        isEnabled = Self.enable(session)
        observers = [AVCaptureSession.wasInterruptedNotification, AVCaptureSession.interruptionEndedNotification].map {
            NotificationCenter.default.addObserver(forName: $0, object: session, queue: nil) { _ in changed() }
        }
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
