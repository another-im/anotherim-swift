import AVFoundation
import Foundation

/// What a call shows and keeps on around it: the call's own screen or only the system's ring, the screen kept
/// awake, the proximity sensor, our camera sent while the app is away.
enum CallPresentation {
    /// on the iPhone and the iPad an incoming call rings in the system's banner alone, and our screen comes once it is
    /// answered; on the Mac our ringing screen stays, as it was, until the Mac's ring is checked
    static let systemRingsAlone = !ProcessInfo.processInfo.isMacCatalystApp
    /// the system stops the camera of an app in the background; a Mac's window put away keeps it
    static let pausesVideoAway = !ProcessInfo.processInfo.isMacCatalystApp
    /// a video call goes on in the system's picture in picture on the iPhone and the iPad (an iPad app on a Mac
    /// too); the Mac keeps the bar alone
    static let usesSystemPiP = !ProcessInfo.processInfo.isMacCatalystApp

    /// Our call screen over the app. A ringing incoming call is always CallKit's: one it refused is declined
    /// (`handleIncoming`), so none rings without a way to answer.
    static func showsScreen(_ call: ActiveCall, minimised: Bool, systemRingsAlone: Bool = systemRingsAlone) -> Bool {
        if call.isIncomingRinging {
            return !systemRingsAlone && call.isKnownToCallKit
        }
        return !minimised
    }

    /// What the call's window over the app draws (`CallWindow`): nothing, the bar of a call put aside, or the call's
    /// screen.
    enum Layer {
        case none
        case bar
        case screen
    }

    static func layer(_ call: ActiveCall?, minimised: Bool, systemRingsAlone: Bool = systemRingsAlone) -> Layer {
        guard let call else { return .none }
        if showsScreen(call, minimised: minimised, systemRingsAlone: systemRingsAlone) {
            return .screen
        }
        return minimised && call.isLive ? .bar : .none
    }

    /// Our camera takes the large place, swapped there, only while it is on and there: off, the peer's video (or
    /// their picture) has it back, so the screen is never our black placeholder under the bars.
    static func showsSelfViewLarge(_ call: ActiveCall, swapped: Bool) -> Bool {
        swapped && call.isLocalVideoAvailable && call.isVideoEnabled
    }

    /// A connected video call goes on in the system's picture in picture when it is folded into the bar or the app
    /// is left (`CallSystemPiP`); a voice call, one not yet connected or one on the Mac has the bar alone.
    static func offersSystemPiP(_ call: ActiveCall?, usesSystemPiP: Bool = usesSystemPiP) -> Bool {
        guard usesSystemPiP, let call else { return false }
        return call.isVideo && call.state == .connected
    }

    /// The call's window takes a touch only on what it draws: all of it under the screen, the bar's frame (and any
    /// other view drawn while minimised) under the bar; elsewhere the touch goes to the app below.
    static func takesTouch(at point: CGPoint, layer: Layer, drawn: some Sequence<CGRect>) -> Bool {
        switch layer {
        case .none: false
        case .bar: drawn.contains { $0.contains(point) }
        case .screen: true
        }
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

    /// The proximity sensor darkens the screen at the ear, so the cheek presses nothing, while a live voice call goes
    /// on without CallKit (it refused the start) and its sound comes from the earpiece alone; a call CallKit has is
    /// left to the system, a video call is looked at, the speaker or a headset is not held to the ear. Devices without
    /// the sensor ignore it.
    static func monitorsProximity(_ call: ActiveCall?, outputs: [AVAudioSession.Port]) -> Bool {
        guard let call, call.isLive, !call.isVideo, !call.isIncomingRinging, !call.isKnownToCallKit else { return false }
        return !outputs.isEmpty && outputs.allSatisfy { $0 == .builtInReceiver }
    }

    /// Whether the engine is to send our camera: the user's choice, held off while the app is away where the system
    /// stops the camera, so the peer sees the video paused instead of a frozen frame; unless the camera runs on there
    /// (`CameraAway.runsAway`).
    static func sendsVideo(userOn: Bool, inFront: Bool, pausesAway: Bool = pausesVideoAway, cameraRunsAway: Bool = false) -> Bool {
        userOn && (inFront || !pausesAway || cameraRunsAway)
    }

    /// Where our camera stands besides the user's choice: the app in front or away, and away whether the camera can
    /// still run.
    struct CameraAway {
        var inFront: Bool
        /// the system's picture in picture shows the call
        var systemPiPActive = false
        /// the capture session was let use the camera while multitasking (`CameraMultitasking`)
        var multitasking = false
        /// the system has the camera: picture in picture put aside, the phone locked
        var interrupted = false

        /// away, the camera runs only in the system's picture in picture, let multitask and not taken by the system
        var runsAway: Bool {
            systemPiPActive && multitasking && !interrupted
        }
    }
}
