import Foundation
@preconcurrency import WebRTC

// video added to or ended in a one-to-one call that is up (media_host.tcl, the app's renegotiation): our own offer,
// which the engine turns into a content-add and answers with the peer's word; the peer's offer, crossing ours, rolls
// ours back; a line the answer rejected let go; the peer's new video taken to receive only
extension WebRTCWrapper {
    /// the camera bound to a video line the call already sends on (negotiated with video, or our own line taken);
    /// false when there is none and video needs an offer
    func useCameraSlot(pc: String) async -> Bool {
        guard let peer = peers[pc], !peer.isGroupLeg else { return false }
        guard let slot = peer.connection.transceivers.first(where: { $0.mediaType == .video && Self.sends($0) }) else { return false }
        await bindCamera(peer, to: slot.sender)
        await applyCapture(peer)
        return true
    }

    /// a video line of ours with the camera on it, and the offer for it as the engine's `localDescription`; nothing
    /// offered when no offer can be made now (another under way, no connection) or the camera would not start
    func addVideo(pc: String) async -> CallVideoOffer {
        guard let peer = peers[pc], !peer.isGroupLeg, peer.ownVideo == nil, peer.connection.signalingState == .stable else { return .notNow }
        // a line of its own: a line the peer's video came on is answered for receiving alone, and the engine has no
        // way to turn it around
        let track = await cameraTrack(peer)
        let lineInit = RTCRtpTransceiverInit()
        lineInit.direction = .sendRecv
        lineInit.streamIds = ["stream"]
        guard let line = peer.connection.addTransceiver(with: track, init: lineInit) else { return .notNow }
        peer.ownVideo = line.sender
        guard await applyCapture(peer) else {
            stopOwnVideo(peer)
            return .cameraFailed
        }
        do {
            let offer = try await createOffer(peer.connection, constraints: RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil))
            try await applyLocalDescription(peer.connection, type: offer.type, sdp: offer.sdp)
        } catch {
            stopOwnVideo(peer)
            continuation.yield(.diagnostic(pc: pc, message: "video offer not made", fields: ["error": String(describing: error)]))
            return .notNow
        }
        // the peer's offer came meanwhile and rolled ours back
        guard peers[pc] === peer, peer.ownVideo != nil, peer.connection.signalingState == .haveLocalOffer else { return .notNow }
        let sdp = peer.connection.localDescription?.sdp ?? ""
        emitHost(pc, "localDescription", ["sdp": .string(sdp), "sdpType": "offer"])
        return .sent
    }

    /// the peer's offer came while ours waits: ours is rolled back, which the engine already counts refused
    func rollBackOwnOffer(_ peer: Peer) async {
        guard peer.connection.signalingState == .haveLocalOffer else { return }
        do {
            try await applyLocalDescription(peer.connection, type: .rollback, sdp: "")
        } catch {
            continuation.yield(.diagnostic(pc: peer.handle, message: "rollback failed", fields: ["error": String(describing: error)]))
        }
    }

    /// the peer's offer we cannot answer, taken back so the connection stands as before it
    func rollBackRemoteOffer(_ peer: Peer) async {
        guard peer.connection.signalingState == .haveRemoteOffer else { return }
        do {
            try await applyRemoteDescription(peer.connection, type: .rollback, sdp: "")
        } catch {
            continuation.yield(.diagnostic(pc: peer.handle, message: "rollback failed", fields: ["error": String(describing: error)]))
        }
    }

    /// after the peer's offer: our line rolled back would come up again in the next offer as a content nobody asked for
    func dropOrphanedOwnVideo(_ peer: Peer) async {
        guard let sender = peer.ownVideo else { return }
        let line = peer.connection.transceivers.first { $0.sender.senderId == sender.senderId }
        guard line?.mid.isEmpty ?? true else { return }
        stopOwnVideo(peer)
    }

    /// after the answer to our offer: a video line it rejected (port 0) loses its camera
    func releaseRejectedOwnVideo(_ peer: Peer, answer sdp: String) async {
        guard let sender = peer.ownVideo else { return }
        let line = peer.connection.transceivers.first { $0.sender.senderId == sender.senderId }
        if let line, !line.isStopped, !Self.rejectedMids(sdp).contains(line.mid) {
            peer.ownVideo = nil
            return
        }
        stopOwnVideo(peer)
    }

    func stopOwnVideo(_ peer: Peer) {
        guard let sender = peer.ownVideo else { return }
        peer.ownVideo = nil
        sender.track = nil
        if let line = peer.connection.transceivers.first(where: { $0.sender.senderId == sender.senderId }), !line.isStopped {
            line.stopInternal()
        }
    }

    /// a line negotiated for us to send on
    static func sends(_ transceiver: RTCRtpTransceiver) -> Bool {
        guard !transceiver.isStopped else { return false }
        var direction = RTCRtpTransceiverDirection.inactive
        guard transceiver.currentDirection(&direction) else { return false }
        return direction == .sendRecv || direction == .sendOnly
    }

    /// how a line new in the peer's offer is answered: the call's first lines and new audio both ways, so a camera
    /// or microphone attached later needs no renegotiation; video the peer adds to a call that is up only received,
    /// so it never turns our camera on and ours comes on a line of its own
    nonisolated static func answerDirection(_ kind: RTCRtpMediaType, renegotiating: Bool) -> RTCRtpTransceiverDirection {
        renegotiating && kind == .video ? .recvOnly : .sendRecv
    }

    /// the mids of the lines a description rejects: an m-line whose port is 0
    nonisolated static func rejectedMids(_ sdp: String) -> Set<String> {
        var rejected: Set<String> = []
        var portZero = false
        for line in sdp.split(whereSeparator: \.isNewline) {
            if line.hasPrefix("m=") {
                portZero = line.split(separator: " ").dropFirst().first == "0"
            } else if portZero, line.hasPrefix("a=mid:") {
                rejected.insert(String(line.dropFirst("a=mid:".count)))
            }
        }
        return rejected
    }
}
