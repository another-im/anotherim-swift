import AVFoundation
import CallKit
import Foundation

#if targetEnvironment(macCatalyst)
    /// The Mac has no working CallKit (CXProvider and CXCallController do
    /// nothing there), so the calls model talks to this one under the same
    /// name and interface.
    typealias CallKitController = InAppCallController
#endif

/// CallKitController's interface without CallKit, for Mac Catalyst: what
/// the system would do, done in the app. A request (start, answer, end,
/// mute) comes straight back as the action CXProvider would have performed,
/// so CallsModel runs the same path; an incoming call rings with a looping
/// ringtone while the app's own call screen (CallScreen's incoming controls)
/// shows it; and the audio session CallKit would activate once an answer or
/// a start is fulfilled -- and deactivate when the call ends -- is
/// activated here by hand.
///
/// Built on every platform so the tests (an iOS simulator) can drive it; it
/// stands in for CallKitController only on the Mac.
final class InAppCallController: @unchecked Sendable {
    enum ActionKind: Hashable {
        case start
        case answer
        case end
        case mute
    }

    enum Event {
        /// `(kind, callKitID, actionID)`; the action waits for `complete`.
        case action(ActionKind, UUID, UUID)
        case mute(UUID, UUID, Bool)
        case transactionFailed(ActionKind, UUID, String)
        case actionTimedOut(ActionKind, UUID)
        case audioSession(Bool)
        case reset
    }

    /// What plays while a call rings.
    protocol Ringer: AnyObject {
        func start()
        func stop()
    }

    /// What activates the audio session; the tests' does nothing.
    protocol AudioSession: AnyObject {
        func activate()
        func deactivate()
    }

    let events: AsyncStream<Event>
    private let continuation: AsyncStream<Event>.Continuation
    private let lock = NSLock()
    private var pendingActions: [UUID: (kind: ActionKind, callID: UUID)] = [:]
    private var ringingCallID: UUID?
    private var audioCallID: UUID?
    private let ringer: Ringer
    private let audio: AudioSession

    init(ringer: Ringer = CallRingtone(), audio: AudioSession = CallAudioSession()) {
        self.ringer = ringer
        self.audio = audio
        let stream = AsyncStream.makeStream(of: Event.self, bufferingPolicy: .unbounded)
        events = stream.stream
        continuation = stream.continuation
    }

    /// The call that rings now, if any (for the tests and the diagnostics).
    var ringing: UUID? {
        lock.withLock { ringingCallID }
    }

    /// The call holding the audio session, if any.
    var audioActiveFor: UUID? {
        lock.withLock { audioCallID }
    }

    // MARK: - Requests

    func requestStart(_ call: ActiveCall) {
        perform(.start, callID: call.callKitID)
    }

    func requestAnswer(_ call: ActiveCall) {
        requestAnswer(callID: call.callKitID)
    }

    func requestAnswer(callID: UUID) {
        stopRinging(callID)
        perform(.answer, callID: callID)
    }

    func requestEnd(_ call: ActiveCall) {
        requestEnd(callID: call.callKitID)
    }

    func requestEnd(callID: UUID) {
        stopRinging(callID)
        perform(.end, callID: callID)
    }

    func requestMute(_ call: ActiveCall, muted: Bool) {
        let actionID = UUID()
        lock.withLock { pendingActions[actionID] = (.mute, call.callKitID) }
        continuation.yield(.mute(call.callKitID, actionID, muted))
    }

    // MARK: - Reports

    func reportIncoming(_ call: ActiveCall) async throws {
        try await reportIncoming(callID: call.callKitID, name: call.name, video: call.isVideo)
    }

    /// The call rings (the app's call screen shows it) until it is
    /// answered, declined or reported ended.
    func reportIncoming(callID: UUID, name _: String, video _: Bool) async throws {
        let start = lock.withLock { () -> Bool in
            let idle = ringingCallID == nil
            ringingCallID = callID
            return idle
        }
        if start {
            ringer.start()
        }
    }

    func updateIncoming(_: ActiveCall) {}

    func reportConnected(_: ActiveCall) {}

    func reportEnded(_ call: ActiveCall, reason: CXCallEndedReason) {
        reportEnded(callID: call.callKitID, reason: reason)
    }

    func reportEnded(callID: UUID, reason _: CXCallEndedReason) {
        stopRinging(callID)
        releaseAudio(callID)
    }

    /// An action done: a fulfilled start or answer takes the audio
    /// session, a fulfilled end gives it back -- what CXProvider's
    /// didActivate and didDeactivate say on iOS.
    func complete(_ actionID: UUID, success: Bool) {
        guard let action = lock.withLock({ pendingActions.removeValue(forKey: actionID) }) else { return }
        guard success else { return }
        switch action.kind {
        case .start, .answer:
            let take = lock.withLock { () -> Bool in
                guard audioCallID != action.callID else { return false }
                audioCallID = action.callID
                return true
            }
            if take {
                audio.activate()
                continuation.yield(.audioSession(true))
            }

        case .end:
            releaseAudio(action.callID)

        case .mute:
            break
        }
    }

    // MARK: - Internals

    private func perform(_ kind: ActionKind, callID: UUID) {
        let actionID = UUID()
        lock.withLock { pendingActions[actionID] = (kind, callID) }
        continuation.yield(.action(kind, callID, actionID))
    }

    private func stopRinging(_ callID: UUID) {
        let stop = lock.withLock { () -> Bool in
            guard ringingCallID == callID else { return false }
            ringingCallID = nil
            return true
        }
        if stop {
            ringer.stop()
        }
    }

    private func releaseAudio(_ callID: UUID) {
        let release = lock.withLock { () -> Bool in
            guard audioCallID == callID else { return false }
            audioCallID = nil
            return true
        }
        if release {
            continuation.yield(.audioSession(false))
            audio.deactivate()
        }
    }
}

// MARK: - The ringtone

/// A looping ringtone through AVAudioPlayer: one bundled with the app
/// (`ringtone.caf`, `.m4a` or `.mp3`) when there is one, else the system's
/// (a macOS ringtone, then the Submarine alert sound, which every Mac has).
/// None is bundled today.
final class CallRingtone: InAppCallController.Ringer, @unchecked Sendable {
    private var player: AVAudioPlayer?

    /// Where a ringtone is looked for, in order.
    static var candidates: [URL] {
        var urls = ["caf", "m4a", "mp3"].compactMap { Bundle.main.url(forResource: "ringtone", withExtension: $0) }
        urls += [
            "/System/Library/PrivateFrameworks/ToneLibrary.framework/Versions/A/Resources/Ringtones/Opening.m4r",
            "/System/Library/PrivateFrameworks/ToneLibrary.framework/Versions/A/Resources/Ringtones/Reflection.m4r",
            "/System/Library/PrivateFrameworks/ToneLibrary.framework/Versions/A/Resources/Ringtones/Summit.m4r",
            "/System/Library/Sounds/Submarine.aiff"
        ].map { URL(fileURLWithPath: $0) }
        return urls
    }

    func start() {
        DispatchQueue.main.async { [self] in
            stopNow()
            for url in Self.candidates where FileManager.default.fileExists(atPath: url.path) {
                guard let player = try? AVAudioPlayer(contentsOf: url) else { continue }
                player.numberOfLoops = -1
                if player.play() {
                    self.player = player
                    return
                }
            }
        }
    }

    func stop() {
        DispatchQueue.main.async { [self] in
            stopNow()
        }
    }

    private func stopNow() {
        player?.stop()
        player = nil
    }
}

// MARK: - The audio session

/// What CallKit does on iOS before a call's media flows: the session in
/// play-and-record for a voice chat, active.
final class CallAudioSession: InAppCallController.AudioSession {
    func activate() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playAndRecord, mode: .voiceChat, options: [.allowBluetoothHFP, .defaultToSpeaker])
        try? session.setActive(true)
    }

    func deactivate() {
        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
    }
}
