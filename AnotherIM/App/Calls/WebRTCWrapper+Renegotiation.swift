import Foundation
@preconcurrency import WebRTC

// video added to a one-to-one call that has none of ours to send on: our own offer, which the engine turns into a
// content-add and answers with the peer's word; the peer's offer crossing ours rolled back first; a line the answer
// rejected let go
extension WebRTCWrapper {
    /// the camera bound to a video line the call already sends on (negotiated with video, or the peer's added line
    /// answered for sending); false when there is none and video needs an offer
    func useCameraSlot(pc: String) async -> Bool {
        guard let peer = peers[pc], !peer.isGroupLeg else { return false }
        guard let slot = peer.connection.transceivers.first(where: { $0.mediaType == .video && Self.sends($0) }) else { return false }
        await bindCamera(peer, to: slot.sender)
        await applyCapture(peer)
        return true
    }

    /// a video line of ours with the camera on it, and the offer for it as the engine's `localDescription`; false
    /// when no offer could be made now (another under way, no connection)
    func addVideo(pc: String) async -> Bool {
        guard let peer = peers[pc], !peer.isGroupLeg, peer.ownVideo == nil, peer.connection.signalingState == .stable else { return false }
        // added as a track, not a transceiver: crossed by the peer's offer and rolled back, it can be taken by the
        // peer's new video line (jsep 5.10)
        let track = await cameraTrack(peer)
        guard let sender = peer.connection.add(track, streamIds: ["stream"]) else { return false }
        peer.ownVideo = sender
        await applyCapture(peer)
        let constraints = RTCMediaConstraints(
            mandatoryConstraints: [
                kRTCMediaConstraintsOfferToReceiveAudio: kRTCMediaConstraintsValueTrue,
                kRTCMediaConstraintsOfferToReceiveVideo: kRTCMediaConstraintsValueTrue
            ],
            optionalConstraints: nil
        )
        do {
            let offer = try await createOffer(peer.connection, constraints: constraints)
            try await applyLocalDescription(peer.connection, type: offer.type, sdp: offer.sdp)
        } catch {
            stopOwnVideo(peer)
            continuation.yield(.diagnostic(pc: pc, message: "video offer not made", fields: ["error": String(describing: error)]))
            return false
        }
        guard peers[pc] === peer else { return false }
        let sdp = peer.connection.localDescription?.sdp ?? ""
        emitHost(pc, "localDescription", ["sdp": .string(sdp), "sdpType": "offer"])
        return true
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

    /// after the peer's offer: our line, rolled back and taken by none of its lines, would come up again in the
    /// next offer as a content nobody asked for
    func dropOrphanedOwnVideo(_ peer: Peer) async {
        guard let sender = peer.ownVideo else { return }
        guard let line = peer.connection.transceivers.first(where: { $0.sender.senderId == sender.senderId }) else {
            peer.ownVideo = nil
            return
        }
        guard line.mid.isEmpty else {
            // taken by the peer's video line: ours from now on, no longer an offer of ours
            peer.ownVideo = nil
            return
        }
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
