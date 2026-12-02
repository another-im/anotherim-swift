import Foundation

// MARK: - Calls history

extension TackyAPI {
    /// Rows whose `content.type == "call"`, newest first.
    func callsHistory(_ acc: String, limit: Int = 50, before: Int64? = nil) async throws -> [TackyMessage] {
        try await backend.request(TackyWire.Calls.history(acc: acc, before: before, limit: limit)).arrayValue.map(TackyMessage.init)
    }

    /// Take one ended call off the history (the row stays in its chat).
    func callsHide(_ acc: String, chat: String, id: String) async throws {
        _ = try await backend.request(TackyWire.Calls.hide(acc: acc, chat: chat, id: id))
    }
}

// MARK: - Calls

extension TackyAPI {
    /// Ring a contact; the reply is the call's sid, and `calls Outgoing` precedes it.
    func callsStart(_ acc: String, to: String, video: Bool) async throws -> String {
        try await backend.request(TackyWire.Calls.start(acc: acc, to: to, video: video)).stringValue
    }

    func callsAccept(_ acc: String, sid: String) async {
        await backend.tell(TackyWire.Calls.accept(acc: acc, sid: sid))
    }

    /// XEP-0167 `<mute/>` or `<unmute/>` for the call's audio: the peer's screen can say we are muted.
    /// Needs the Jingle session, so a call still ringing is refused; nothing is made of the refusal.
    func callsSetMute(_ acc: String, sid: String, muted: Bool) async {
        _ = try? await backend.request(TackyWire.Calls.setMute(acc: acc, on: muted, sid: sid, media: "audio"))
    }

    func callsReject(_ acc: String, sid: String, reason: String = "decline") async {
        await backend.tell(TackyWire.Calls.reject(acc: acc, sid: sid, reason: reason))
    }

    func callsHangup(_ acc: String, sid: String, reason: String = "success") async {
        await backend.tell(TackyWire.Calls.hangup(acc: acc, sid: sid, reason: reason))
    }

    func callsSetVideo(_ acc: String, sid: String, on: Bool) async {
        await backend.tell(TackyWire.Calls.setVideo(acc: acc, on: on, sid: sid))
    }

    /// Every call in flight for an account.
    func callsList(_ acc: String) async throws -> [CallRow] {
        try await backend.request(TackyWire.Calls.list(acc: acc)).arrayValue.map(CallRow.init)
    }

    /// The `host` media backend's answers (media_host.tcl): `localDescription`
    /// `{sdp, sdpType}`, `iceCandidate {candidate, mid?}`, `gatheringState
    /// {state}`, `connectionState {state}`, `track {track, kind, mid}`,
    /// `error {op, reason}`; every one carries `pc` and `type`.
    func mediaHostEvent(pc: String, type: String, fields: TackyArgs) async {
        // The event's own fields ride beside the two the schema names.
        await backend.tell(TackyWire.Media.hostEvent(pc: pc, type: type).merging(fields))
    }

    func mediaBackend() async throws -> String {
        try await backend.request(TackyWire.Media.backend()).stringValue
    }

    // The remote media engine's four reports, in reply to `calls
    // MediaOpen`/`MediaRemote`/`MediaCandidate`/`MediaClose`; notifies,
    // which the backend turns into Jingle. The strings are the peer
    // connection's own.

    /// `type` is `offer` or `answer`.
    func callsLocalDescription(_ acc: String, sid: String, sdp: String, type: String) async {
        await backend.tell(TackyWire.Calls.localDescription(acc: acc, sdp: sdp, sid: sid, type: type))
    }

    func callsLocalCandidate(_ acc: String, sid: String, candidate: String, mid: String) async {
        await backend.tell(TackyWire.Calls.localCandidate(acc: acc, candidate: candidate, mid: mid, sid: sid))
    }

    func callsMediaState(_ acc: String, sid: String, state: String) async {
        await backend.tell(TackyWire.Calls.mediaState(acc: acc, sid: sid, state: state))
    }

    /// This side could not do its half; the backend ends the session properly.
    func callsMediaFailed(_ acc: String, sid: String, reason: String) async {
        await backend.tell(TackyWire.Calls.mediaFailed(acc: acc, reason: reason, sid: sid))
    }

    // The data channel's three reports (JINGLE-FT.md §2.3), for a peer
    // connection the backend opened with `data 1`: it carries a file.

    /// `open` or `closed`.
    func callsDataState(_ acc: String, sid: String, state: String) async {
        await backend.tell(TackyWire.Calls.dataState(acc: acc, sid: sid, state: state))
    }

    func callsDataMessage(_ acc: String, sid: String, bytes: Data) async {
        await backend.tell(TackyWire.Calls.dataMessage(acc: acc, b64: bytes, sid: sid))
    }

    /// The send buffer fell under the low mark: the backend may hand over another window.
    func callsDataLow(_ acc: String, sid: String) async {
        await backend.tell(TackyWire.Calls.dataLow(acc: acc, sid: sid))
    }
}

// MARK: - Audio and video devices

extension TackyAPI {
    // Process-wide, so no `acc`: one pick applies to every live call on
    // every account. The setters are notifies; `audio PreferredDevice`,
    // `Volume` and `video PreferredCamera` confirm them.

    /// `native` when the backend does a call's media itself, `remote` when it
    /// hands the peer connection to the host.
    func audioEngine() async throws -> TackyTypes.MediaEngine {
        try await backend.call(TackyWire.Audio.engine())
    }

    func audioEnumerateDevices() async throws -> TackyTypes.AudioEnumerateDevicesReply {
        try await backend.call(TackyWire.Audio.enumerateDevices())
    }

    /// 0...1 for the microphone (`capture`) or the speaker (`playback`).
    func audioSetVolume(kind: String, volume: Double) async {
        await backend.tell(TackyWire.Audio.setVolume(kind: kind, volume: volume))
    }

    /// Linear gain, 1.0 when never set; the setting table stores text, so it may come as a string.
    func audioGetVolume(kind: String) async throws -> Double {
        let reply = try await backend.request(TackyWire.Audio.getVolume(kind: kind))
        return reply.double ?? Double(reply.stringValue) ?? 1
    }

    /// "" is the system default, which is also what a never-set pref reads as.
    func audioGetPreferredDevice(kind: String) async throws -> String {
        try await backend.request(TackyWire.Audio.getPreferredDevice(kind: kind)).stringValue
    }

    func audioSetPreferredDevice(kind: String, id: String) async {
        await backend.tell(TackyWire.Audio.setPreferredDevice(id: id, kind: kind))
    }

    func videoEnumerateCameras() async throws -> [TackyTypes.CameraDevice] {
        try await backend.call(TackyWire.Video.enumerateCameras())
    }

    func videoGetPreferredCamera() async throws -> String {
        try await backend.request(TackyWire.Video.getPreferredCamera()).stringValue
    }

    func videoSetPreferredCamera(_ id: String) async {
        await backend.tell(TackyWire.Video.setPreferredCamera(id: id))
    }
}
