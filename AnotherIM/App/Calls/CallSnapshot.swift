import SwiftUI

enum CallPhase: Equatable, Sendable {
    case placing
    case ringingOut
    case ringingIn
    case connecting
    case live
    case ended(CallEnd)
}

struct CallEnd: Equatable, Sendable {
    var outcome: CallOutcome
    var reason: String
    var failed: Bool
    var at: Date
}

enum CallCameraRefusal: Equatable, Sendable {
    case permission
    case peer
    case engine
    case busy
}

enum CallCamera: Equatable, Sendable {
    case off
    case pending
    case on
    case refused(CallCameraRefusal)
}

struct CallPeerMedia: Equatable, Sendable {
    var sendsVideo = false
    var videoMuted = false
    var audioMuted = false
    var held = false
}

enum CallAudioRoute: Equatable, Sendable {
    case receiver
    case speaker
    case headset
}

enum CallFold: Equatable, Sendable {
    case open
    case bar
    case pip
}

enum CallSurface: Equatable, Sendable {
    case none
    case bar
    case screen
}

/// A corner the small video stands in.
enum CallTileCorner: CaseIterable, Sendable {
    case topLeading
    case topTrailing
    case bottomLeading
    case bottomTrailing

    var isTop: Bool {
        self == .topLeading || self == .topTrailing
    }

    var isLeading: Bool {
        self == .topLeading || self == .bottomLeading
    }
}

struct CallSecurity: Equatable, Sendable {
    var encryption = ""
    var trust = ""
    var sas: [CallSASEmoji] = []
}

struct CallSnapshot: Equatable, Identifiable, Sendable {
    let id: String
    let callKitID: UUID
    let account: BareJID
    let peer: BareJID
    var name: String
    let direction: CallDirection
    var phase: CallPhase
    var connectedAt: Date?
    var isMuted = false
    var camera = CallCamera.off
    var isCameraPausedAway = false
    var isSelfViewRendering = false
    var isSelfViewMirrored = true
    var peerMedia = CallPeerMedia()
    var isPeerVideoRendering = false
    var route = CallAudioRoute.receiver
    var security = CallSecurity()
    var warning = ""
    var notice: String?
    var isKnownToCallKit = false

    var isLive: Bool {
        if case .ended = phase { return false }
        return true
    }

    var isRingingIn: Bool {
        phase == .ringingIn
    }

    var isCameraOn: Bool {
        camera == .on && !isCameraPausedAway
    }

    var showsPeerVideo: Bool {
        phase == .live && isPeerVideoRendering && !peerMedia.videoMuted && !peerMedia.held
    }

    var videoInPlay: Bool {
        isCameraOn || showsPeerVideo
    }
}

struct CallStage: Equatable, Sendable {
    var fold = CallFold.open
    var tileCorner = CallTileCorner.bottomTrailing
    var isSelfViewLarge = false
}

struct CallActions {
    var accept: @MainActor () -> Void = {}
    var decline: @MainActor () -> Void = {}
    var hangUp: @MainActor () -> Void = {}
    var retry: @MainActor () -> Void = {}
    var close: @MainActor () -> Void = {}
    var toggleMute: @MainActor () -> Void = {}
    var toggleSpeaker: @MainActor () -> Void = {}
    var toggleCamera: @MainActor () -> Void = {}
    var flipCamera: @MainActor () -> Void = {}
    var fold: @MainActor () -> Void = {}
    var unfold: @MainActor () -> Void = {}
    var dismissNotice: @MainActor () -> Void = {}
}

struct CallVideoViews {
    var peer: @MainActor () -> AnyView
    var mine: @MainActor (_ mirrored: Bool) -> AnyView
}

@MainActor
final class CallScreenModel: ObservableObject {
    @Published var call: CallSnapshot?
    @Published var stage = CallStage()
    var actions = CallActions()
    var video = CallVideoViews(peer: { AnyView(Color.black) }, mine: { _ in AnyView(Color.black) })
}

enum CallRules {
    /// on the iPhone and the iPad an incoming call rings in the system's banner alone; the Mac shows our screen
    static let systemRingsAlone = !ProcessInfo.processInfo.isMacCatalystApp
    /// the system stops the camera of an app in the background; a Mac's window put away keeps it
    static let pausesVideoAway = !ProcessInfo.processInfo.isMacCatalystApp

    static func surface(_ call: CallSnapshot?, stage: CallStage, systemRingsAlone: Bool = systemRingsAlone) -> CallSurface {
        guard let call else { return .none }
        switch call.phase {
        case .ringingIn:
            return !systemRingsAlone && call.isKnownToCallKit ? .screen : .none

        case .ended:
            return .screen

        case .placing, .ringingOut, .connecting, .live:
            return stage.fold == .open ? .screen : .bar
        }
    }

    static func takesTouch(at point: CGPoint, surface: CallSurface, drawn: some Sequence<CGRect>) -> Bool {
        switch surface {
        case .none: false
        case .bar: drawn.contains { $0.contains(point) }
        case .screen: true
        }
    }

    static func showsSelfViewLarge(_ call: CallSnapshot, stage: CallStage) -> Bool {
        stage.isSelfViewLarge && call.isCameraOn && call.isSelfViewRendering
    }

    static func showsCameraButton(_ call: CallSnapshot) -> Bool {
        call.isLive && !call.isRingingIn
    }

    static func showsFlipButton(_ call: CallSnapshot) -> Bool {
        call.camera == .on
    }

    static func keepsScreenAwake(_ call: CallSnapshot?, stage: CallStage, systemRingsAlone: Bool = systemRingsAlone) -> Bool {
        guard let call, call.isLive else { return false }
        return surface(call, stage: stage, systemRingsAlone: systemRingsAlone) == .screen || call.videoInPlay
    }

    static func monitorsProximity(_ call: CallSnapshot?) -> Bool {
        guard let call, call.isLive, !call.isRingingIn, !call.videoInPlay, !call.isKnownToCallKit else { return false }
        return call.route == .receiver
    }

    /// while the peer sends video, paused or held too: picture in picture then shows their picture and why
    static func offersSystemPiP(_ call: CallSnapshot?, stage _: CallStage) -> Bool {
        guard let call else { return false }
        return call.phase == .live && call.peerMedia.sendsVideo
    }

    static func callKitHasVideo(_ call: CallSnapshot) -> Bool {
        call.videoInPlay
    }

    static func sendsCamera(intentOn: Bool, inFront: Bool, pausesAway: Bool = pausesVideoAway) -> Bool {
        intentOn && (inFront || !pausesAway)
    }

    static func routeForCameraOn(_ route: CallAudioRoute) -> CallAudioRoute {
        route == .receiver ? .speaker : route
    }
}
