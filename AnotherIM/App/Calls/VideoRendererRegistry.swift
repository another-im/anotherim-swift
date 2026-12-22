import Foundation
@preconcurrency import WebRTC

final class RTCVideoTrackBox: @unchecked Sendable {
    let value: RTCVideoTrack

    init(_ value: RTCVideoTrack) {
        self.value = value
    }
}

/// The screen's two views on the call's tracks, and a second renderer of the peer's video (the system's picture in
/// picture): while that one is attached the screen is not seen, so its views are kept off the tracks, and they are
/// put back on once it goes.
@MainActor
final class VideoRendererRegistry {
    enum Kind {
        case local
        case remote
    }

    private weak var local: (any RTCVideoRenderer)?
    private weak var remote: (any RTCVideoRenderer)?
    /// a second renderer of the peer's video, held only while it is wanted
    private var extraRemote: (any RTCVideoRenderer)?
    private var localTrack: RTCVideoTrackBox?
    private var remoteTrack: RTCVideoTrackBox?

    private var screenDraws: Bool {
        extraRemote == nil
    }

    func install(_ view: any RTCVideoRenderer, kind: Kind) {
        switch kind {
        case .local:
            local = view
            if screenDraws {
                localTrack?.value.add(view)
            }

        case .remote:
            remote = view
            if screenDraws {
                remoteTrack?.value.add(view)
            }
        }
    }

    func remove(_ view: any RTCVideoRenderer, kind: Kind) {
        switch kind {
        case .local:
            if screenDraws {
                localTrack?.value.remove(view)
            }
            if local === view {
                local = nil
            }

        case .remote:
            if screenDraws {
                remoteTrack?.value.remove(view)
            }
            if remote === view {
                remote = nil
            }
        }
    }

    func attachExtraRemote(_ renderer: any RTCVideoRenderer) {
        if let extraRemote {
            remoteTrack?.value.remove(extraRemote)
        } else {
            takeScreenOff()
        }
        extraRemote = renderer
        remoteTrack?.value.add(renderer)
    }

    func detachExtraRemote() {
        guard let extraRemote else { return }
        remoteTrack?.value.remove(extraRemote)
        self.extraRemote = nil
        if let local {
            localTrack?.value.add(local)
        }
        if let remote {
            remoteTrack?.value.add(remote)
        }
    }

    func setTrack(_ track: RTCVideoTrackBox?, kind: Kind) {
        switch kind {
        case .local:
            if let local, screenDraws {
                localTrack?.value.remove(local)
                track?.value.add(local)
            }
            localTrack = track

        case .remote:
            if let remote, screenDraws {
                remoteTrack?.value.remove(remote)
                track?.value.add(remote)
            }
            if let extraRemote {
                remoteTrack?.value.remove(extraRemote)
                track?.value.add(extraRemote)
            }
            remoteTrack = track
        }
    }

    func clear() {
        if let extraRemote {
            remoteTrack?.value.remove(extraRemote)
        } else {
            takeScreenOff()
        }
        extraRemote = nil
        localTrack = nil
        remoteTrack = nil
    }

    private func takeScreenOff() {
        if let local {
            localTrack?.value.remove(local)
        }
        if let remote {
            remoteTrack?.value.remove(remote)
        }
    }
}
