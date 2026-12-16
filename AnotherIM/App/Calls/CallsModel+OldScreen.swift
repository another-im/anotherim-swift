import Foundation
import SwiftUI

// the old call screen's view of the model (CallScreen, CallOverlay, CallWindow, CallStatusLabel, CallSecurityKey,
// CallSystemPiP), read off `screen` and nothing else, until the new screen takes its place; this file goes then,
// with `activeCall` and `isMinimised` in CallsModel.swift and `mirrorForOldScreen`'s call in `callChanged`

enum CallState: Equatable, Sendable {
    case calling
    case ringing
    case incoming
    case connecting
    case connected
    case ended
    case failed

    var isTerminal: Bool {
        self == .ended || self == .failed
    }
}

/// the call as the old screen reads it, made from the snapshot and the stage
struct ActiveCall: Equatable, Identifiable, Sendable {
    let id: String
    let callKitID: UUID
    let account: BareJID
    let peer: BareJID
    var name: String
    let direction: CallDirection
    var video: Bool
    var state: CallState
    var isKnownToCallKit = false
    var connectedAt: Date?
    var outcome: CallOutcome?
    var endReason = ""
    var warning = ""
    var encryption = ""
    var trust = ""
    var sas: [CallSASEmoji] = []
    var isMuted = false
    var isSpeakerEnabled = false
    var isVideoEnabled = false
    var isLocalVideoAvailable = false
    var isRemoteVideoAvailable = false
    var peerVideoMuted = false
    var peerAudioMuted = false
    var peerHeld = false
    var isSelfViewMirrored = true
    var surface = CallSurface.none
    var offersSystemPiP = false
    var selfViewCanBeLarge = false

    init(id: String, callKitID: UUID = UUID(), account: BareJID, peer: BareJID, name: String, direction: CallDirection, video: Bool, state: CallState) {
        self.id = id
        self.callKitID = callKitID
        self.account = account
        self.peer = peer
        self.name = name
        self.direction = direction
        self.video = video
        self.state = state
    }

    init(_ call: CallSnapshot, stage: CallStage) {
        self.init(
            id: call.id, callKitID: call.callKitID, account: call.account, peer: call.peer, name: call.name,
            direction: call.direction, video: CallRules.showsCameraButton(call) || call.videoInPlay, state: Self.state(call.phase)
        )
        isKnownToCallKit = call.isKnownToCallKit
        connectedAt = call.connectedAt
        if case .ended(let end) = call.phase {
            outcome = end.outcome
            endReason = end.reason
        }
        warning = call.warning
        encryption = call.security.encryption
        trust = call.security.trust
        sas = call.security.sas
        isMuted = call.isMuted
        isSpeakerEnabled = call.route == .speaker
        isVideoEnabled = call.camera == .on || call.camera == .pending
        isLocalVideoAvailable = call.isSelfViewRendering
        isRemoteVideoAvailable = call.showsPeerVideo
        peerVideoMuted = call.peerMedia.videoMuted
        peerAudioMuted = call.peerMedia.audioMuted
        peerHeld = call.peerMedia.held
        isSelfViewMirrored = call.isSelfViewMirrored
        surface = CallRules.surface(call, stage: stage)
        offersSystemPiP = CallRules.offersSystemPiP(call, stage: stage)
        selfViewCanBeLarge = CallRules.showsSelfViewLarge(call, stage: CallStage(isSelfViewLarge: true))
    }

    static func state(_ phase: CallPhase) -> CallState {
        switch phase {
        case .placing: .calling
        case .ringingOut: .ringing
        case .ringingIn: .incoming
        case .connecting: .connecting
        case .live: .connected
        case .ended(let end): end.failed ? .failed : .ended
        }
    }

    var isVideo: Bool { video }
    var isIncomingRinging: Bool { state == .incoming }
    var isLive: Bool { !state.isTerminal }
    var isEndingOrFinished: Bool { state.isTerminal }
    var isPeerVideoPaused: Bool { peerVideoMuted || peerHeld }
    var isRemoteVideoReady: Bool { isRemoteVideoAvailable && state == .connected && !isPeerVideoPaused }
}

/// the old screen's rules, read off what `ActiveCall` took from `CallRules`
enum CallPresentation {
    typealias Layer = CallSurface

    static let usesSystemPiP = !ProcessInfo.processInfo.isMacCatalystApp

    static func showsScreen(_ call: ActiveCall, minimised _: Bool) -> Bool {
        call.surface == .screen
    }

    static func layer(_ call: ActiveCall?, minimised _: Bool) -> Layer {
        call?.surface ?? .none
    }

    static func takesTouch(at point: CGPoint, layer: Layer, drawn: some Sequence<CGRect>) -> Bool {
        CallRules.takesTouch(at: point, surface: layer, drawn: drawn)
    }

    static func showsSelfViewLarge(_ call: ActiveCall, swapped: Bool) -> Bool {
        swapped && call.selfViewCanBeLarge
    }

    static func offersSystemPiP(_ call: ActiveCall?) -> Bool {
        usesSystemPiP && call?.offersSystemPiP == true
    }
}

extension CallsModel {
    func mirrorForOldScreen(stage: CallStage) {
        let mirrored = call.map { ActiveCall($0, stage: stage) }
        if mirrored != activeCall { activeCall = mirrored }
        let minimised = stage.fold != .open
        if minimised != isMinimised { isMinimised = minimised }
    }

    var selfViewCorner: CallTileCorner {
        get { screen.stage.tileCorner }
        set {
            objectWillChange.send()
            screen.stage.tileCorner = newValue
        }
    }

    var isSelfViewSwapped: Bool {
        get { screen.stage.isSelfViewLarge }
        set {
            objectWillChange.send()
            screen.stage.isSelfViewLarge = newValue
        }
    }

    var notice: String? {
        call?.notice
    }

    func minimise() { fold() }
    func restore() { unfold() }
    func toggleVideo() { toggleCamera() }
    func switchCamera() { flipCamera() }
    func accept(sid _: String) { accept() }
    func reject(sid _: String) { decline() }
    func closeFinished() { close() }
}
