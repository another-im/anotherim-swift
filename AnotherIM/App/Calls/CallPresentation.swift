import Foundation

/// What a call shows and keeps on around it: the call's own screen or only the system's ring, the screen kept
/// awake, our camera sent while the app is away.
enum CallPresentation {
    /// on the iPhone and the iPad an incoming call rings in the system's banner alone, and our screen comes once it is
    /// answered; on the Mac our ringing screen stays, as it was, until the Mac's ring is checked
    static let systemRingsAlone = !ProcessInfo.processInfo.isMacCatalystApp
    /// the system stops the camera of an app in the background; a Mac's window put away keeps it
    static let pausesVideoAway = !ProcessInfo.processInfo.isMacCatalystApp

    /// Our call screen over the app. A ringing incoming call is always CallKit's: one it refused is declined
    /// (`handleIncoming`), so none rings without a way to answer.
    static func showsScreen(_ call: ActiveCall, minimised: Bool, systemRingsAlone: Bool = systemRingsAlone) -> Bool {
        if call.isIncomingRinging {
            return !systemRingsAlone && call.isKnownToCallKit
        }
        return !minimised
    }

    /// The screen stays lit while a live call's screen is shown, a voice call's too, and while a minimised video call
    /// sends our camera.
    static func keepsScreenAwake(_ call: ActiveCall?, minimised: Bool, systemRingsAlone: Bool = systemRingsAlone) -> Bool {
        guard let call, call.isLive else { return false }
        if minimised {
            return call.isVideo && call.isVideoEnabled
        }
        return showsScreen(call, minimised: false, systemRingsAlone: systemRingsAlone)
    }

    /// Whether the engine is to send our camera: the user's choice, held off while the app is away where the system
    /// stops the camera, so the peer sees the video paused instead of a frozen frame.
    static func sendsVideo(userOn: Bool, inFront: Bool, pausesAway: Bool = pausesVideoAway) -> Bool {
        userOn && (inFront || !pausesAway)
    }
}
