import Foundation
@preconcurrency import WebRTC

#if os(iOS)
typealias RTCVideoView = RTCMTLVideoView
#else
typealias RTCVideoView = RTCMTLNSVideoView
#endif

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

    private weak var local: RTCVideoView?
    private weak var remote: RTCVideoView?
    private var localTrack: RTCVideoTrackBox?
    private var remoteTrack: RTCVideoTrackBox?

    func install(_ view: RTCVideoView, kind: Kind) {
        switch kind {
        case .local:
            local = view
            localTrack?.value.add(view)

        case .remote:
            remote = view
            remoteTrack?.value.add(view)
        }
    }

    func remove(_ view: RTCVideoView, kind: Kind) {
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
        localTrack = nil
        remoteTrack = nil
    }
}
