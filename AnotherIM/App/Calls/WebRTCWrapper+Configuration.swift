import Foundation
@preconcurrency import WebRTC

extension WebRTCWrapper {
    /// The peer's configuration: the servers createPeer listed and, under
    /// the installation's `ice_relay_only` (libtacky 1.2.13, createPeer's
    /// `relayOnly`), the ICE transport policy relay, so only TURN-relayed
    /// candidates are gathered and sent and the peer learns no address of
    /// this device.
    nonisolated static func makeConfiguration(_ servers: [ICEServerSpec], relayOnly: Bool) -> RTCConfiguration {
        let configuration = RTCConfiguration()
        configuration.sdpSemantics = .unifiedPlan
        configuration.bundlePolicy = .balanced
        configuration.rtcpMuxPolicy = .negotiate
        configuration.continualGatheringPolicy = .gatherContinually
        configuration.iceTransportPolicy = relayOnly ? .relay : .all
        configuration.iceServers = makeICEServers(servers, relayOnly: relayOnly)
        return configuration
    }

    /// The server's list (XEP-0215, as the backend fetched it); public STUN
    /// only when it advertised none, so a call still leaves the LAN. Not
    /// under relay only: STUN finds the address that is to stay hidden, and
    /// the backend then lists TURN services alone.
    nonisolated static func makeICEServers(_ servers: [ICEServerSpec], relayOnly: Bool) -> [RTCIceServer] {
        var result: [RTCIceServer] = servers.map { server in
            if server.username.isEmpty, server.credential.isEmpty {
                return RTCIceServer(urlStrings: [server.url])
            }
            return RTCIceServer(urlStrings: [server.url], username: server.username, credential: server.credential)
        }
        if result.isEmpty, !relayOnly {
            result = [
                RTCIceServer(urlStrings: ["stun:stun.l.google.com:19302"]),
                RTCIceServer(urlStrings: ["stun:stun.cloudflare.com:3478"])
            ]
        }
        return result
    }
}
