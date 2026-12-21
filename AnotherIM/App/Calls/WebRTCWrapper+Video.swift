import AVFoundation
import CoreMedia
import Foundation
@preconcurrency import WebRTC

// the camera and the peer's video. the camera is bound to a sender by the engine (`attachVideoSender`) or by this
// side (`useCameraSlot`, `addVideo`), but captures only while it may (`capturing`): for the one-to-one call the
// user's choice as the model passes it (`cameraWanted`) and the engine's mute together; for a group call's leg the
// engine's word alone, as before
extension WebRTCWrapper {
    /// `attachVideoSender {track}`: the camera onto that transceiver's sender, plus the self-view
    func attachVideoSender(_ command: MediaHostCommand) async {
        guard let peer = peers[command.pc] else { return }
        guard let transceiver = transceiver(for: command.track, kind: .video, peer: peer) else {
            emitError(command.pc, op: "attachVideoSender", reason: "no video transceiver for \(command.track)", fatal: false)
            return
        }
        // the camera runs for one leg only: another leg of a group call goes without our video, as
        // media_host.tcl asks of an app that cannot share it
        if peer.localVideoTrack == nil, peers.values.contains(where: { $0 !== peer && $0.capturer != nil }) {
            emitError(command.pc, op: "attachVideoSender", reason: "the camera is in use by another leg", fatal: false)
            return
        }
        await bindCamera(peer, to: transceiver.sender)
        transceiver.setDirection(.sendRecv, error: nil)
        peer.engineVideoOn = true
        await applyCapture(peer)
    }

    /// `attachVideoReceiver {track}`: render the peer's video from that transceiver when it already carries a track;
    /// otherwise the delegate installs it when the track starts
    func attachVideoReceiver(_ command: MediaHostCommand) async {
        guard let peer = peers[command.pc] else { return }
        guard let transceiver = transceiver(for: command.track, kind: .video, peer: peer) else {
            emitError(command.pc, op: "attachVideoReceiver", reason: "no video transceiver for \(command.track)", fatal: false)
            return
        }
        if let track = transceiver.receiver.track as? RTCVideoTrack {
            await installRemoteVideo(track, peer: peer)
        }
    }

    /// `setVideoEnabled {on}`: the engine's mute of the camera, the track staying negotiated
    func setVideoEnabled(_ command: MediaHostCommand) async {
        guard let peer = peers[command.pc] else { return }
        peer.engineVideoOn = command.args["on"].boolValue
        await applyCapture(peer)
    }

    /// the one-to-one call's camera wanted or not; repeated, it changes nothing
    func setCameraWanted(_ wanted: Bool) async {
        guard wanted != cameraWanted else { return }
        cameraWanted = wanted
        for peer in peers.values where !peer.isGroupLeg {
            await applyCapture(peer)
        }
    }

    func switchCamera() async {
        cameraState.toggle()
        for peer in peers.values where capturing(peer) {
            await stopCapture(peer)
            await startCapture(peer)
        }
    }

    /// the camera may capture for this connection now
    func capturing(_ peer: Peer) -> Bool {
        peer.capturer != nil && peer.engineVideoOn && (peer.isGroupLeg || cameraWanted)
    }

    /// the camera's track onto `sender`; nothing captures yet
    func bindCamera(_ peer: Peer, to sender: RTCRtpSender) async {
        sender.track = await cameraTrack(peer)
    }

    /// the camera's track and capturer for this connection, made once
    func cameraTrack(_ peer: Peer) async -> RTCVideoTrack {
        if let existing = peer.localVideoTrack { return existing }
        let source = factory.videoSource()
        let capturer = RTCCameraVideoCapturer(delegate: source)
        let context = peer.context
        peer.capturer = capturer
        peer.camera = CameraMultitasking(session: capturer.captureSession) { [weak self] takenByAnotherApp in
            Task { await self?.cameraAccessChanged(context, takenByAnotherApp: takenByAnotherApp) }
        }
        cameraAccessChanged(context)
        let track = factory.videoTrack(with: source, trackId: "video-\(UUID().uuidString)")
        track.isEnabled = false
        peer.localVideoTrack = track
        await registry.setTrack(RTCVideoTrackBox(track), kind: .local)
        return track
    }

    /// the capture started or stopped as `capturing` says, the track enabled with it; false when it would not start
    @discardableResult
    func applyCapture(_ peer: Peer) async -> Bool {
        guard let capturer = peer.capturer else { return true }
        let on = capturing(peer)
        peer.localVideoTrack?.isEnabled = on
        let session = capturer.captureSession
        if on {
            if session.isRunning {
                continuation.yield(.localVideo(pc: peer.handle, available: true))
            } else {
                return await startCapture(peer)
            }
        } else {
            // a camera the system holds stays asked for, so it runs again by itself once given back
            if !session.isInterrupted {
                await stopCapture(peer)
            }
            continuation.yield(.localVideo(pc: peer.handle, available: false))
        }
        return true
    }

    func cameraAccessChanged(_ context: WebRTCCallbackContext, takenByAnotherApp: Bool = false) {
        guard let peer = peer(for: context), let capturer = peer.capturer else { return }
        let multitasking = peer.camera?.isEnabled ?? false
        continuation.yield(.cameraAccess(pc: peer.handle, multitasking: multitasking, interrupted: capturer.captureSession.isInterrupted))
        if takenByAnotherApp, !peer.isGroupLeg, capturing(peer) {
            continuation.yield(.cameraFailed(pc: peer.handle, refusal: .inUse))
        }
    }

    /// false when the camera would not start: a group call's leg tells the engine (`attachVideoSender`, fatal 0, that
    /// leg goes without video), a one-to-one call's the model, which turns the camera off and tells the engine so
    @discardableResult
    func startCapture(_ peer: Peer) async -> Bool {
        guard let capturer = peer.capturer, capturing(peer) else { return true }
        let position = cameraState.position
        guard let device = RTCCameraVideoCapturer.captureDevices().first(where: { $0.position == position })
            ?? RTCCameraVideoCapturer.captureDevices().first
        else {
            captureFailed(peer, .unavailable, reason: "no camera available")
            return false
        }
        guard let format = preferredFormat(for: device) else {
            captureFailed(peer, .unavailable, reason: "camera has no supported format")
            return false
        }
        let maxFPS = format.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 30
        let fps = max(15, min(30, Int(maxFPS.rounded(.down))))
        let handle = peer.handle

        let failure: Error? = await withCheckedContinuation { continuation in
            capturer.startCapture(with: device, format: format, fps: fps) { error in
                continuation.resume(returning: error)
            }
        }
        guard peers[handle] === peer else { return true }
        if let failure {
            captureFailed(peer, Self.captureRefusal(failure), reason: "camera capture failed: \(failure.localizedDescription)")
            return false
        }
        // turned off while it started
        guard capturing(peer) else {
            await stopCapture(peer)
            return true
        }
        continuation.yield(.camera(pc: handle, mirrored: WebRTCCameraState.mirrors(device.position)))
        continuation.yield(.localVideo(pc: handle, available: true))
        return true
    }

    func captureFailed(_ peer: Peer, _ refusal: CallCameraRefusal, reason: String) {
        if peer.isGroupLeg {
            emitError(peer.handle, op: "attachVideoSender", reason: reason, fatal: false)
        } else {
            continuation.yield(.diagnostic(pc: peer.handle, message: "camera did not start", fields: ["reason": reason]))
            continuation.yield(.cameraFailed(pc: peer.handle, refusal: refusal))
        }
    }

    /// a capture the system would not start, in the camera's terms
    nonisolated static func captureRefusal(_ error: Error) -> CallCameraRefusal {
        let error = error as NSError
        guard error.domain == AVFoundationErrorDomain else { return .engine }
        switch AVError.Code(rawValue: error.code) {
        case .deviceAlreadyUsedByAnotherSession: return .inUse
        case .deviceNotConnected, .deviceWasDisconnected: return .unavailable
        case .applicationIsNotAuthorizedToUseDevice: return .permission
        default: return .engine
        }
    }

    func stopCapture(_ peer: Peer) async {
        guard let capturer = peer.capturer else { return }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            capturer.stopCapture { continuation.resume() }
        }
    }

    func preferredFormat(for device: AVCaptureDevice) -> AVCaptureDevice.Format? {
        let targetWidth: Int32 = 1280
        let targetHeight: Int32 = 720
        return RTCCameraVideoCapturer.supportedFormats(for: device).min { lhs, rhs in
            let left = CMVideoFormatDescriptionGetDimensions(lhs.formatDescription)
            let right = CMVideoFormatDescriptionGetDimensions(rhs.formatDescription)
            let leftScore = abs(left.width - targetWidth) + abs(left.height - targetHeight)
            let rightScore = abs(right.width - targetWidth) + abs(right.height - targetHeight)
            return leftScore < rightScore
        }
    }
}
