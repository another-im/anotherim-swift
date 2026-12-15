import Foundation

/// What a call shows and keeps on around it: the call's own screen, our camera sent while the app is away.
enum CallPresentation {
    /// the system stops the camera of an app in the background; a Mac's window put away keeps it
    static let pausesVideoAway = !ProcessInfo.processInfo.isMacCatalystApp

    /// Our call screen over the app, away while the call is minimised; a ringing incoming call once CallKit has it.
    static func showsScreen(_ call: ActiveCall, minimised: Bool) -> Bool {
        if call.isIncomingRinging {
            return call.isKnownToCallKit
        }
        return !minimised
    }

    /// Whether the engine is to send our camera: the user's choice, held off while the app is away where the system
    /// stops the camera, so the peer sees the video paused instead of a frozen frame.
    static func sendsVideo(userOn: Bool, inFront: Bool, pausesAway: Bool = pausesVideoAway) -> Bool {
        userOn && (inFront || !pausesAway)
    }
}
