import Foundation
@preconcurrency import WebRTC

final class RTCVideoTrackBox: @unchecked Sendable {
    let value: RTCVideoTrack

    init(_ value: RTCVideoTrack) {
        self.value = value
    }
}

@MainActor
final class VideoRendererRegistry {
    enum Kind {
        case local
        case remote
    }

    private weak var local: RTCMTLVideoView?
    private weak var remote: RTCMTLVideoView?
    /// a second renderer of the peer's video, held only while it is wanted
    private var extraRemote: (any RTCVideoRenderer)?
    private var localTrack: RTCVideoTrackBox?
    private var remoteTrack: RTCVideoTrackBox?

    func install(_ view: RTCMTLVideoView, kind: Kind) {
        switch kind {
        case .local:
            local = view
            localTrack?.value.add(view)

        case .remote:
            remote = view
            remoteTrack?.value.add(view)
        }
    }

    func remove(_ view: RTCMTLVideoView, kind: Kind) {
        switch kind {
        case .local:
            localTrack?.value.remove(view)
            if local === view {
                local = nil
            }

        case .remote:
            remoteTrack?.value.remove(view)
            if remote === view {
                remote = nil
            }
        }
    }

    func attachExtraRemote(_ renderer: any RTCVideoRenderer) {
        detachExtraRemote()
        extraRemote = renderer
        remoteTrack?.value.add(renderer)
    }

    func detachExtraRemote() {
        if let extraRemote {
            remoteTrack?.value.remove(extraRemote)
        }
        extraRemote = nil
    }

    func setTrack(_ track: RTCVideoTrackBox?, kind: Kind) {
        switch kind {
        case .local:
            if let local {
                localTrack?.value.remove(local)
                track?.value.add(local)
            }
            localTrack = track

        case .remote:
            if let remote {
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
        if let local {
            localTrack?.value.remove(local)
        }
        if let remote {
            remoteTrack?.value.remove(remote)
        }
        detachExtraRemote()
        localTrack = nil
        remoteTrack = nil
    }
}
