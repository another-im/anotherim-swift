import Foundation

/// What a call keeps on around it: our camera sent while the app is away.
enum CallPresentation {
    /// the system stops the camera of an app in the background; a Mac's window put away keeps it
    static let pausesVideoAway = !ProcessInfo.processInfo.isMacCatalystApp

    /// Whether the engine is to send our camera: the user's choice, held off while the app is away where the system
    /// stops the camera, so the peer sees the video paused instead of a frozen frame.
    static func sendsVideo(userOn: Bool, inFront: Bool, pausesAway: Bool = pausesVideoAway) -> Bool {
        userOn && (inFront || !pausesAway)
    }
}
