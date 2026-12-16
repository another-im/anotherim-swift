import AVFoundation
import CallKit
import Combine
import Foundation
import UIKit

// swiftlint:disable file_length

/// The one call the app carries, over Tacky's `calls` module.
///
/// The backend owns Jingle, the call state, the ring timers, the SDP and
/// the history row; this model reads its events (`Outgoing`, `Incoming`,
/// `Ringing`, `Active`, `Ended`, `Failed`, `Warning`, `Security`, the video
/// ones) into `activeCall`, sends the four notifies back (`calls accept`,
/// `reject`, `hangup`, `set_video`), forwards every `media HostCommand` to
/// `WebRTCWrapper` and every one of its answers to `media host_event`, and
/// keeps CallKit and the VoIP pushes in step with all of it.
///
/// One call at a time (`CXProviderConfiguration.maximumCallGroups = 1`): a
/// second `Incoming` is refused as busy.
@MainActor
final class CallsModel: ObservableObject {
    /// A VoIP push reported to CallKit before the backend saw the call;
    /// matched to the `calls Incoming` by sid.
    fileprivate struct PendingVoIPPush {
        enum Action: Equatable {
            case answer
            case end
        }

        let callKitID: UUID
        let peer: BareJID
        let isVideo: Bool
        /// The push named the caller from the server's roster: a contact.
        var isVouched = false
        var action: Action?
        var answerActionID: UUID?
        var timeout: Task<Void, Never>?

        var isEnded: Bool {
            action == .end
        }
    }

    /// A `calls start` on its way, so the `Outgoing` that precedes the
    /// reply can carry the name and the video flag.
    private struct PendingOutgoing {
        let account: BareJID
        let peer: BareJID
        let name: String
        let video: Bool
    }

    @Published private(set) var activeCall: ActiveCall? { didSet { callChanged(from: oldValue) } }
    /// The live call folded into the bar over the app (`CallMinimisedBar`), its screen away; its media goes on.
    @Published private(set) var isMinimised = false { didSet { keepScreenAwake() } }
    /// The corner of the small video on the call's screen (`CallVideoTile`), kept while the tile and the screen come
    /// and go, reset with each call.
    @Published var selfViewCorner = CallTileCorner.topTrailing
    /// Our video swapped into the large place on the call's screen by a tap on the small one, kept as the corner is.
    @Published var isSelfViewSwapped = false
    /// A transient line for the screen that asked: a refused `calls start`,
    /// a denied permission. Cleared after a few seconds.
    @Published private(set) var notice: String?
    let rendererRegistry: VideoRendererRegistry
    let screen = CallScreenModel()
    let logger: AppLogger

    private let runtime: XMPPRuntime
    private let callKit: any CallKitReporting
    private let rtc: WebRTCWrapper
    private var runtimeTask: Task<Void, Never>?
    private var callKitTask: Task<Void, Never>?
    private var rtcTask: Task<Void, Never>?
    private var cleanupTask: Task<Void, Never>?
    private var noticeTask: Task<Void, Never>?
    private var pendingVoIPPushes: [String: PendingVoIPPush] = [:]
    private var pendingOutgoing: PendingOutgoing?
    private var acceptsIncomingCalls = true
    /// The app in front or in the background, where the system stops the camera unless it can run on there
    /// (`CallPresentation.sendsVideo`).
    private var camera = CallPresentation.CameraAway(inFront: UIApplication.shared.applicationState != .background)
    /// What the engine was last told of our camera, by sid; a video call starts with it on.
    private var toldVideo: (sid: String, on: Bool)?
    private var isScreenKeptAwake = false
    /// The system's idle timer; the tests' in its place.
    var setScreenAwake: @MainActor (Bool) -> Void = { UIApplication.shared.isIdleTimerDisabled = $0 }
    /// The system's proximity sensor; the tests' in its place.
    var setProximityMonitored: @MainActor (Bool) -> Void = { UIDevice.current.isProximityMonitoringEnabled = $0 }
    private var isProximityMonitored = false
    /// Where the system sends the sound now; the tests' in its place.
    var audioOutputs: @MainActor () -> [AVAudioSession.Port] = { AVAudioSession.sharedInstance().currentRoute.outputs.map(\.portType) }
    private var routeTask: Task<Void, Never>?
    private var allowsCallsFromUnknown = true
    /// The rings no event may be left to stop (`CallRingWatch`), on `now`.
    private var ringWatch = CallRingWatch()
    private var ringWatchTask: Task<Void, Never>?
    private let now: () -> ContinuousClock.Instant
    /// The roster for the call tier, which cannot read it (`CallerMirror`).
    private var callers: CallerMirror
    private let callersURL: URL?
    /// A `calls start` is being prepared (the permissions, the name): the
    /// one call's slot, taken before the first suspension so a second tap
    /// finds it busy.
    private var isPlacingCall = false
    /// The sids `handleIncoming` is working on: the `Incoming` event and a
    /// `ready`'s `calls list` bring the same call at once, and a second
    /// pass across the first's suspensions found the push taken and the
    /// call already held, and turned it away as busy.
    private var incomingInFlight: Set<String> = []
    /// the accounts whose roster is being read, true when a push came meanwhile and it is read once more
    private var rosterReads: [BareJID: Bool] = [:]
    /// The microphone and camera check; the tests' answers in place of the
    /// system's.
    var checkPermissions: (Bool) async -> CallPermissionResult = { await CallPermissions.check(video: $0) }

    /// From an answer to the call's propose arriving: the store opened, the
    /// accounts connected, the archive caught up.
    private static let answeredPushTimeout: Duration = .seconds(30)
    /// libtacky's `offer_timeout` as last read (`readRingCap`), for a ring a
    /// push starts before the backend can be asked.
    static let ringCapKey = "calls.offerTimeout"

    /// Opens a locked store for a call the person answered from a push
    /// (`AppEnvironment.unlockToAnswer`); false when it could not.
    var openStoreToAnswer: (() async -> Bool)?
    /// A call is over (or a pushed one rang out): a store a call opened on
    /// the lock screen is locked again (`AppEnvironment`).
    var onCallOver: (() async -> Void)?

    init(
        runtime: XMPPRuntime,
        logger: AppLogger,
        callKit: any CallKitReporting,
        now: @escaping () -> ContinuousClock.Instant = { ContinuousClock.now },
        callersURL: URL? = CallerMirror.defaultURL()
    ) {
        self.runtime = runtime
        self.logger = logger
        self.callKit = callKit
        self.now = now
        self.callersURL = callersURL
        callers = CallerMirror.load(from: callersURL)
        ringWatch.ringCap = CallRingWatch.ringCap(setting: UserDefaults.standard.string(forKey: Self.ringCapKey))
        let registry = VideoRendererRegistry()
        rendererRegistry = registry
        rtc = WebRTCWrapper(registry: registry)
    }

    deinit {
        runtimeTask?.cancel()
        callKitTask?.cancel()
        rtcTask?.cancel()
        cleanupTask?.cancel()
        noticeTask?.cancel()
        ringWatchTask?.cancel()
        routeTask?.cancel()
        for pending in pendingVoIPPushes.values {
            pending.timeout?.cancel()
        }
    }

    private var api: TackyAPI {
        runtime.api
    }

    // MARK: - What the environment asks

    /// returns once the runtime's events are heard: one emitted before that would be lost
    func start() async {
        guard runtimeTask == nil else { return }
        let subscribed = Task { [runtime] in await runtime.events(where: CallsModel.wants) }
        runtimeTask = Task { [weak self] in
            let events = await subscribed.value
            for await event in events {
                guard !Task.isCancelled else { return }
                await self?.handle(event)
            }
        }
        callKitTask = Task { [weak self, callKit] in
            for await event in callKit.events {
                guard !Task.isCancelled else { return }
                await self?.handle(event)
            }
        }
        rtcTask = Task { [weak self, rtc] in
            let events = await rtc.events
            for await event in events {
                guard !Task.isCancelled else { return }
                await self?.handle(event)
            }
        }
        routeTask = Task { @MainActor [weak self] in
            for await _ in NotificationCenter.default.notifications(named: AVAudioSession.routeChangeNotification) {
                self?.monitorProximity()
            }
        }
        _ = await subscribed.value
    }

    func stop() async {
        runtimeTask?.cancel()
        runtimeTask = nil
        callKitTask?.cancel()
        callKitTask = nil
        rtcTask?.cancel()
        rtcTask = nil
        routeTask?.cancel()
        routeTask = nil
        cleanupTask?.cancel()
        cleanupTask = nil
        for (_, pending) in pendingVoIPPushes {
            pending.timeout?.cancel()
            if let answerActionID = pending.answerActionID {
                callKit.complete(answerActionID, success: false)
            }
            if !pending.isEnded {
                callKit.reportEnded(callID: pending.callKitID, reason: .failed)
            }
        }
        pendingVoIPPushes.removeAll()
        pendingOutgoing = nil
        await terminateActiveCall()
        endRings()
    }

    func setForeground(_ foreground: Bool) {
        acceptsIncomingCalls = foreground
        camera.inFront = foreground
        syncVideoSent()
    }

    func setCallsFromUnknownEnabled(_ enabled: Bool) {
        allowsCallsFromUnknown = enabled
    }

    /// End whatever is in flight, now: the account is going away or the
    /// store is locking. The backend is told, CallKit is told, the screen
    /// is cleared.
    func terminateActiveCall() async {
        guard let call = activeCall else {
            await rtc.closeAll()
            return
        }
        if call.isLive {
            if call.isIncomingRinging {
                await api.callsReject(call.account.rawValue, sid: call.id, reason: "decline")
            } else {
                await api.callsHangup(call.account.rawValue, sid: call.id, reason: "success")
            }
            if call.isKnownToCallKit, !call.endedByCallKit {
                callKit.reportEnded(call, reason: .failed)
            }
        }
        await rtc.closeAll()
        if !call.isKnownToCallKit || !Self.callKitActivatesAudio {
            await rtc.setAudioActiveWithoutCallKit(false)
        }
        cleanupTask?.cancel()
        cleanupTask = nil
        activeCall = nil
    }

    // MARK: - VoIP push

    /// PushKit woke us for a call: tell CallKit at once, under a UUID the
    /// `calls Incoming` with this sid will inherit. `false` when there is
    /// nothing to report (a call already known, one in progress, or one
    /// that is over: the same propose pushed again).
    func reportIncomingVoIPPush(_ push: AppCallPush) async -> Bool {
        let sid = push.sessionID
        if activeCall?.id == sid { return false }
        if pendingVoIPPushes[sid] != nil { return false }
        if ringWatch.isOver(sid, at: now()) {
            log("incoming push for a call that is over", sid: sid)
            return false
        }
        guard !hasLiveCall, let peer = bareJID(push.sender) else { return false }
        if isStrangerPush(push, peer: peer) {
            await refuseStrangerPush(sid: sid, video: push.media.contains(.video))
            return true
        }

        var pending = PendingVoIPPush(callKitID: UUID(), peer: peer, isVideo: push.media.contains(.video))
        pending.isVouched = push.name != nil
        pendingVoIPPushes[sid] = pending
        do {
            try await callKit.reportIncoming(callID: pending.callKitID, name: push.name ?? peer.rawValue, video: pending.isVideo)
        } catch {
            pendingVoIPPushes.removeValue(forKey: sid)
            log("incoming push CallKit report failed", sid: sid, error: error)
            return false
        }
        // taken while CallKit was told: by the backend's propose, the call now ringing, or by a call-end push
        guard pendingVoIPPushes[sid] != nil else {
            if activeCall?.id == sid { watchRing(sid, confirmed: true) }
            return true
        }
        watchRing(sid, confirmed: false)
        return true
    }

    // MARK: - Placing and answering

    /// Answer the ringing call; through CallKit when it has the call, so
    /// the system's own screen agrees.
    func accept(sid: String) {
        guard let call = activeCall, call.id == sid, call.isIncomingRinging else { return }
        if call.isKnownToCallKit {
            callKit.requestAnswer(call)
        } else {
            Task { [weak self] in
                await self?.acceptCall(actionID: nil)
            }
        }
    }

    /// Decline the ringing call.
    func reject(sid: String) {
        guard let call = activeCall, call.id == sid, call.isIncomingRinging else { return }
        endActiveCall(call)
    }

    /// Hang up whatever is in flight (a ringing incoming call is declined).
    func hangUp() {
        guard let call = activeCall, call.isLive else { return }
        endActiveCall(call)
    }

    /// Place the same call again after it ended or failed.
    func retry() {
        guard let call = activeCall, call.isEndingOrFinished, call.direction == .outgoing else { return }
        cleanupTask?.cancel()
        cleanupTask = nil
        activeCall = nil
        guard call.peer != call.account, claimPlacing() else { return }
        Task { [weak self] in
            await self?.placeClaimedCall(to: call.peer, account: call.account, video: call.video)
        }
    }

    /// Take the ended call off the screen.
    func closeFinished() {
        guard let call = activeCall, call.isEndingOrFinished else { return }
        cleanupTask?.cancel()
        cleanupTask = nil
        activeCall = nil
    }

    func dismissNotice() {
        noticeTask?.cancel()
        noticeTask = nil
        notice = nil
    }

    // MARK: - Group calls (GROUPCHATS-SPEC.md §3.7)

    /// Whether a group call holds the audio session. Its legs are `calls`
    /// sessions with a `room` (no `Incoming`/`Outgoing`, no `activeCall`);
    /// their media goes through the same `media HostCommand`s, so only the
    /// session, CallKit's job in a 1:1 call, is the app's to open here.
    @Published private(set) var isInGroupCall = false
    @Published private(set) var isGroupCallMuted = false
    @Published private(set) var isGroupCallSpeakerOn = true
    /// The room of the group call holding the session.
    private var groupCallRoom: String?

    /// The session follows the backend's word, wherever the call was started
    /// or answered from and whether a room screen is open: `Joined` opens it,
    /// that call's `Left` closes it (a failed start never got past `Joined`).
    func handleGroupCall(_ event: GroupCallEvent) {
        switch event {
        case .joined(let room, _):
            guard !hasLiveOneToOneCall else { return }
            groupCallRoom = room
            beginGroupCall()

        case .left(let room, _, _):
            guard room == groupCallRoom else { return }
            groupCallRoom = nil
            endGroupCall()

        default:
            break
        }
    }

    func beginGroupCall() {
        guard !isInGroupCall, !hasLiveOneToOneCall else { return }
        isInGroupCall = true
        isGroupCallMuted = false
        let speaker = isGroupCallSpeakerOn
        Task { [rtc] in
            await rtc.setAudioActiveWithoutCallKit(true)
            await rtc.setMuted(false)
            _ = await rtc.setSpeaker(speaker)
        }
    }

    func endGroupCall() {
        guard isInGroupCall else { return }
        isInGroupCall = false
        Task { [rtc] in
            await rtc.setMuted(false)
            await rtc.setAudioActiveWithoutCallKit(false)
        }
    }

    func toggleGroupCallMute() {
        guard isInGroupCall else { return }
        isGroupCallMuted.toggle()
        let muted = isGroupCallMuted
        Task { [rtc] in await rtc.setMuted(muted) }
    }

    func toggleGroupCallSpeaker() {
        guard isInGroupCall else { return }
        isGroupCallSpeakerOn.toggle()
        let enabled = isGroupCallSpeakerOn
        Task { [rtc] in _ = await rtc.setSpeaker(enabled) }
    }
}

// MARK: - A call in flight
extension CallsModel {
    /// The account of the call in flight; the one whose session must stay
    /// up in the background.
    var activeAccount: BareJID? {
        guard let call = activeCall, call.isLive else { return nil }
        return call.account
    }

    /// A call in flight, a 1:1 or a group call: a second is refused as busy.
    var hasLiveCall: Bool {
        hasLiveOneToOneCall || isInGroupCall
    }

    var hasLiveOneToOneCall: Bool {
        if pendingVoIPPushes.values.contains(where: { !$0.isEnded }) { return true }
        if pendingOutgoing != nil || isPlacingCall { return true }
        return activeCall?.isLive ?? false
    }
}

// MARK: - The call-end push
extension CallsModel {
    /// mod_apush's call-end push for `end.sessionID`: another device of ours
    /// answered or declined the call, or the caller gave up, and this device
    /// stops ringing now, whether or not its backend has heard yet. A ring
    /// the push started is ended in CallKit (answered elsewhere, or
    /// unanswered for a retract); one the backend reported is taken off
    /// CallKit and the screen, the backend left to end it on the carbon,
    /// the archive or its timer (a `<reject/>` from here would be a decline
    /// the user never made). A call already answered here goes on. The sid
    /// is remembered, so a late call push or `Incoming` for it rings
    /// nothing.
    ///
    /// True when CallKit still holds a call once the ring is ended (another
    /// call, or this one answered here): PushKit then needs no new report
    /// (Apple DTS: while the app has an active call, it is not required to
    /// report further VoIP pushes as calls). False when the caller must
    /// report one and end it at once -- also when the ring this push ended
    /// was the only call: whether a call ended during the push's handling
    /// still counts is not documented, so it is not relied on.
    func endRingFromPush(_ end: AppCallEndPush) async -> Bool {
        let sid = end.sessionID
        let outcome: CallOutcome = end.reason == .retracted ? .missed : .otherDevice
        log("call-end push", sid: sid, message: end.reason.rawValue)
        if var pending = pendingVoIPPushes.removeValue(forKey: sid) {
            pending.timeout?.cancel()
            pending.timeout = nil
            ringWatch.endedElsewhere(sid, at: now())
            dropPendingVoIPPush(pending, reason: Self.callKitReason(outcome, direction: .incoming))
            ringEnded(sid)
            return hasCallKitCall
        }
        ringWatch.endedElsewhere(sid, at: now())
        if let call = activeCall, call.id == sid, call.isIncomingRinging {
            // callkit hears the end now and the push's report follows; the legs and the store's lock after
            if call.isKnownToCallKit, !call.endedByCallKit {
                callKit.reportEnded(call, reason: Self.callKitReason(outcome, direction: .incoming))
                update(sid) { $0.endedByCallKit = true }
            }
            Task { [weak self] in
                await self?.finish(sid: sid, outcome: outcome, reason: end.reason.rawValue, failed: false, local: false)
            }
        } else {
            ringEnded(sid)
        }
        return hasCallKitCall
    }

    /// The name a call-end push's placeholder call is reported under, for
    /// the Recents entry it leaves: the roster's (the mirror's, as the
    /// backend may be down), else the caller's bare JID.
    func callEndName(_ end: AppCallEndPush) -> String {
        Self.callEndName(end, callers: callers)
    }

    nonisolated static func callEndName(_ end: AppCallEndPush, callers: CallerMirror) -> String {
        let caller = end.caller.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !caller.isEmpty else { return "another.im" }
        return callers.name(caller, account: end.account) ?? caller
    }

    /// A call CallKit is showing: a ring a push reported, or the call in
    /// flight it was told of.
    var hasCallKitCall: Bool {
        if pendingVoIPPushes.values.contains(where: { !$0.isEnded }) { return true }
        guard let call = activeCall, call.isLive else { return false }
        return call.isKnownToCallKit && !call.endedByCallKit
    }
}

// MARK: - Placing a call
extension CallsModel {
    /// Ask the microphone (and the camera), then `calls start`; the
    /// `Outgoing` event makes the call, and a refusal becomes `notice`.
    func startCall(to peer: BareJID, account: BareJID, video: Bool) async {
        guard peer != account else { return }
        guard claimPlacing() else {
            showNotice(String(localized: .callFinishBusy))
            return
        }
        await placeClaimedCall(to: peer, account: account, video: video)
    }

    /// The slot for one call being placed, taken with no suspension before
    /// it: false when a call is in flight or being placed.
    fileprivate func claimPlacing() -> Bool {
        guard !hasLiveCall else { return false }
        isPlacingCall = true
        return true
    }

    /// `startCall` past `claimPlacing`, which it lets go of on every way out.
    fileprivate func placeClaimedCall(to peer: BareJID, account: BareJID, video: Bool) async {
        defer { isPlacingCall = false }
        let permission = await checkPermissions(video)
        guard permission.granted else {
            showNotice(String(localized: .callFinishPermission))
            return
        }
        let name = await contactName(peer, account: account)
        pendingOutgoing = PendingOutgoing(account: account, peer: peer, name: name, video: video)
        defer { pendingOutgoing = nil }
        do {
            let sid = try await api.callsStart(account.rawValue, to: peer.rawValue, video: video)
            // `Outgoing` precedes the reply and has placed the call; if the
            // event was slower than the reply, place it now.
            placeOutgoing(sid: sid, account: account, peer: peer, name: name, video: video)
        } catch {
            log("call start refused", account: account, sid: nil, error: error)
            showNotice(XMPPError.from(error).message)
        }
    }

    /// What `ContactInfoScreen` calls.
    func startOutgoing(owner: BareJID, peer: BareJID, name _: String, media: CallMedia) {
        Task { [weak self] in
            await self?.startCall(to: peer, account: owner, video: media.isVideo)
        }
    }
}

// MARK: - In-call controls

extension CallsModel {
    func toggleMute() {
        guard var call = activeCall, call.isLive else { return }
        call.isMuted.toggle()
        activeCall = call
        let muted = call.isMuted
        Task { [rtc] in
            await rtc.setMuted(muted)
        }
        tellMuted(call)
        if call.isKnownToCallKit {
            callKit.requestMute(call, muted: muted)
        }
    }

    /// The peer is told what our mute is (anotherim-js `tellMuted`): once the
    /// call has its session, so one muted while it rang is told at `Active`.
    func tellMuted(_ call: ActiveCall) {
        guard call.state == .connected || call.state == .connecting else { return }
        let muted = call.isMuted
        Task { [api] in await api.callsSetMute(call.account.rawValue, sid: call.id, muted: muted) }
    }

    func toggleSpeaker() {
        guard var call = activeCall, call.isLive else { return }
        call.isSpeakerEnabled.toggle()
        activeCall = call
        let enabled = call.isSpeakerEnabled
        let sid = call.id
        Task { [weak self, rtc] in
            let applied = await rtc.setSpeaker(enabled)
            guard !applied else { return }
            self?.update(sid) { $0.isSpeakerEnabled = !enabled }
        }
    }

    /// The camera on or off: `calls set_video` (`syncVideoSent`), which the backend answers with a
    /// `setVideoEnabled` command for the peer connection.
    func toggleVideo() {
        guard var call = activeCall, call.isLive, call.video else { return }
        call.isVideoEnabled.toggle()
        activeCall = call
    }

    func switchCamera() {
        guard let call = activeCall, call.isLive, call.video, call.isVideoEnabled else { return }
        Task { [rtc] in
            await rtc.switchCamera()
        }
    }
}

// MARK: - The screen, minimised, kept awake, and the camera while away
extension CallsModel {
    /// Folds the live call into the bar over the app; a ringing call is never folded.
    func minimise() {
        guard let call = activeCall, call.isLive, !call.isIncomingRinging else { return }
        isMinimised = true
    }

    func restore() {
        isMinimised = false
    }

    private func callChanged(from old: ActiveCall?) {
        if activeCall?.id != old?.id {
            if isMinimised {
                isMinimised = false
            }
            if selfViewCorner != .topTrailing {
                selfViewCorner = .topTrailing
            }
            if isSelfViewSwapped {
                isSelfViewSwapped = false
            }
        }
        keepScreenAwake()
        monitorProximity()
        syncVideoSent()
    }

    /// Every change of the call or of the sound's route passes here, the call's end too, so the sensor never outlives
    /// the call.
    private func monitorProximity() {
        let monitored = CallPresentation.monitorsProximity(activeCall, outputs: audioOutputs())
        guard monitored != isProximityMonitored else { return }
        isProximityMonitored = monitored
        setProximityMonitored(monitored)
    }

    /// Every change of the call or of the bar passes here, its end too, so the flag never outlives the call.
    private func keepScreenAwake() {
        let awake = CallPresentation.keepsScreenAwake(activeCall, minimised: isMinimised)
        guard awake != isScreenKeptAwake else { return }
        isScreenKeptAwake = awake
        setScreenAwake(awake)
    }

    /// The call shows in the system's picture in picture (`CallSystemPiP`), where our camera may run on with the app
    /// away.
    var isSystemPiPActive: Bool {
        camera.systemPiPActive
    }

    func setSystemPiPActive(_ active: Bool) {
        camera.systemPiPActive = active
        syncVideoSent()
    }

    /// What the capture session says of our camera: let run while multitasking, taken by the system now.
    func cameraAccessChanged(multitasking: Bool, interrupted: Bool) {
        camera.multitasking = multitasking
        camera.interrupted = interrupted
        syncVideoSent()
    }

    /// The engine hears our camera off while the app is away, where it cannot run, and on again once it is back or
    /// can, the user's choice left as it is: the peer sees the video paused, not its last frame frozen.
    private func syncVideoSent() {
        guard let call = activeCall, call.isLive, call.video else { return }
        let on = CallPresentation.sendsVideo(userOn: call.isVideoEnabled, inFront: camera.inFront, cameraRunsAway: camera.runsAway)
        let told = toldVideo.flatMap { $0.sid == call.id ? $0.on : nil } ?? true
        guard on != told else { return }
        toldVideo = (call.id, on)
        Task { [api] in
            await api.callsSetVideo(call.account.rawValue, sid: call.id, on: on)
        }
    }
}

// MARK: - The backend's events
extension CallsModel {
    /// The kinds `handle(_: XMPPEvent)` acts on, picked on the runtime: a
    /// catch-up's thousands of other events never wake the calls.
    nonisolated static func wants(_ event: XMPPEvent) -> Bool {
        switch event.kind {
        case .call, .groupCall, .mediaHostCommand, .connectionState(.ready), .rosterChanged, .accountRemoved:
            return true

        default:
            return false
        }
    }
}

private extension CallsModel {
    func handle(_ event: XMPPEvent) async {
        switch event.kind {
        case .call(let name, let sid, let args):
            guard let account = event.account else { return }
            await handleCallEvent(name, sid: sid, args: args, account: account)

        case .groupCall(let groupEvent):
            handleGroupCall(groupEvent)

        case .mediaHostCommand(let op, let pc, let args):
            if op == "createPeer", args["room"].stringValue.isEmpty, let call = activeCall, call.isLive, call.state != .connected {
                // The peer proceeded (outgoing) or the offer landed (incoming): media is being set up.
                update(call.id) {
                    $0.state = .connecting
                    $0.isAnswered = true
                }
            }
            await rtc.handle(MediaHostCommand(op: op, pc: pc, args: args))

        case .connectionState(.ready):
            guard let account = event.account else { return }
            await recoverCalls(account)
            await rosterRows(account)
            await readRingCap()

        case .rosterChanged:
            guard let account = event.account else { return }
            readRosterSoon(account)

        case .accountRemoved:
            guard let account = event.account else { return }
            callers.remove(account: account.rawValue)
            saveCallers()

        default:
            break
        }
    }

    func handleCallEvent(_ name: String, sid: String, args: JSONValue, account: BareJID) async {
        // a call between two accounts of this device has one sid on both sides: what the other
        // account hears of it (answered on another device of its own) is not this call's
        if let call = activeCall, call.id == sid, call.account != account {
            log("call event of another account's side", account: account, sid: sid, message: name)
            return
        }
        switch name {
        case "Outgoing":
            let to = args["to"].stringValue
            guard let peer = bareJID(to) else { return }
            if let pending = pendingOutgoing, pending.account == account, pending.peer == peer {
                placeOutgoing(sid: sid, account: account, peer: peer, name: pending.name, video: pending.video)
            } else if activeCall == nil {
                let name = await contactName(peer, account: account)
                placeOutgoing(sid: sid, account: account, peer: peer, name: name, video: false)
            }

        case "Incoming":
            await handleIncoming(sid: sid, account: account, from: args["from"].stringValue, video: args["video"].boolValue)

        case "Ringing":
            update(sid) {
                if $0.state == .calling {
                    $0.state = .ringing
                }
            }

        case "Active":
            update(sid) {
                $0.state = .connected
                $0.isAnswered = true
                if $0.connectedAt == nil {
                    $0.connectedAt = Date()
                }
            }
            if let call = activeCall, call.id == sid, call.isKnownToCallKit {
                callKit.reportConnected(call)
            }
            if let call = activeCall, call.id == sid, call.isMuted { tellMuted(call) }

        case "Ended":
            // `Ended` names no reason: the record's (stale, busy, proxy,
            // retracted, rang out) is the backend's log's alone.
            log("backend Ended", account: account, sid: sid, message: args.serialized())
            let outcome = CallOutcome(wire: args["outcome"].stringValue)
            await finish(sid: sid, outcome: outcome, reason: args["reason"].stringValue, failed: false, local: false)

        case "Failed":
            log("backend Failed", account: account, sid: sid, message: args.serialized())
            await finish(sid: sid, outcome: .failed, reason: args["reason"].stringValue, failed: true, local: false)

        case "Warning":
            update(sid) { $0.warning = args["reason"].stringValue }

        case "Encryption":
            update(sid) {
                $0.encryption = args["encryption"].stringValue
                $0.trust = args["trust"].stringValue
            }

        case "Security":
            update(sid) {
                $0.encryption = args["encryption"].stringValue
                $0.trust = $0.encryption == "omemo" ? args["trust"].stringValue : ""
                $0.sas = CallSASEmoji.parse(emoji: args["sas_emoji"], names: args["sas_names"])
            }

        case "VideoTrack":
            update(sid) { $0.isRemoteVideoAvailable = true }

        case "VideoPreview":
            update(sid) { $0.isLocalVideoAvailable = true }

        case "VideoEnded":
            update(sid) {
                $0.isRemoteVideoAvailable = false
                $0.isLocalVideoAvailable = false
            }

        case "PeerState":
            update(sid) { $0.takePeerState(TackyTypes.CallsPeerStateEvent(fromWire: args)) }

        default:
            break
        }
    }

    func placeOutgoing(sid: String, account: BareJID, peer: BareJID, name: String, video: Bool) {
        if let call = activeCall {
            guard call.id != sid, !call.isLive else { return }
        }
        cleanupTask?.cancel()
        cleanupTask = nil
        let call = ActiveCall(id: sid, account: account, peer: peer, name: name, direction: .outgoing, video: video, state: .calling)
        activeCall = call
        callKit.requestStart(call)
    }

    /// `calls Incoming {sid, from, video}`: the backend has answered the
    /// JMI propose with `ringing`; here the call is refused (unknown
    /// caller, busy) or handed to CallKit, in the background too: a push
    /// that woke the app leaves its session up, and the server pushes no
    /// further call to a session that is up.
    func handleIncoming(sid: String, account: BareJID, from: String, video: Bool) async {
        guard let peer = bareJID(from) else { return }
        if activeCall?.id == sid { return }
        guard incomingInFlight.insert(sid).inserted else { return }
        defer { incomingInFlight.remove(sid) }

        var pending = pendingVoIPPushes.removeValue(forKey: sid)
        pending?.timeout?.cancel()
        pending?.timeout = nil
        if pending != nil {
            ringWatch.confirm(sid)
        }
        #if DEBUG
            AppPushDiagnosticsStore.recordVoIPJMI("received propose=\(sid) matched=\(pending != nil)")
        #endif
        if pending == nil, ringWatch.isEndedElsewhere(sid, at: now()) {
            // A call-end push said so first (`endRingFromPush`): another
            // device of ours took the call, or the caller gave up, before this
            // backend heard. Nothing rings; the backend ends it on the carbon,
            // the archive or its own timer.
            log("incoming call already over elsewhere", account: account, sid: sid)
            return
        }
        if let pending, pending.peer != peer {
            log("incoming push peer mismatch", account: account, sid: sid, message: "\(pending.peer.rawValue) != \(peer.rawValue)")
            dropPendingVoIPPush(pending, reason: .failed)
            ringEnded(sid)
            await api.callsReject(account.rawValue, sid: sid, reason: "decline")
            return
        }
        if let pending, pending.isEnded {
            // Declined from the lock screen before the backend was up.
            log("incoming call declined before its propose came", account: account, sid: sid)
            ringEnded(sid)
            await api.callsReject(account.rawValue, sid: sid, reason: "decline")
            return
        }
        let reportedByPush = pending != nil
        log("incoming call", account: account, sid: sid, message: "from=\(peer.rawValue) pushed=\(reportedByPush) vouched=\(pending?.isVouched ?? false) foreground=\(acceptsIncomingCalls)")

        if !allowsCallsFromUnknown, !(pending?.isVouched ?? false) {
            let known = await isKnownContact(peer, account: account)
            if !known {
                log("incoming call from a stranger declined", account: account, sid: sid, message: peer.rawValue)
                await api.callsReject(account.rawValue, sid: sid, reason: "decline")
                dropPendingVoIPPush(pending, reason: .unanswered)
                ringEnded(sid)
                return
            }
        }
        if hasLiveCall {
            log("incoming call turned away as busy", account: account, sid: sid, message: "a call is live: \(activeCall?.id ?? "a pushed or outgoing one")")
            await api.callsReject(account.rawValue, sid: sid, reason: "busy")
            dropPendingVoIPPush(pending, reason: .unanswered)
            ringEnded(sid)
            return
        }

        let name = await contactName(peer, account: account)
        guard !hasLiveCall else {
            log("incoming call turned away as busy", account: account, sid: sid, message: "a call began while the name was read")
            await api.callsReject(account.rawValue, sid: sid, reason: "busy")
            dropPendingVoIPPush(pending, reason: .unanswered)
            ringEnded(sid)
            return
        }
        cleanupTask?.cancel()
        cleanupTask = nil
        var call = ActiveCall(
            id: sid,
            callKitID: pending?.callKitID ?? UUID(),
            account: account,
            peer: peer,
            name: name,
            direction: .incoming,
            video: video || (pending?.isVideo ?? false),
            state: .incoming
        )

        if let pending {
            call.isKnownToCallKit = true
            activeCall = call
            callKit.updateIncoming(call)
            if pending.action == .answer {
                await acceptCall(actionID: pending.answerActionID)
            }
            return
        }

        activeCall = call
        do {
            try await callKit.reportIncoming(call)
        } catch {
            log("incoming CallKit report failed", account: account, sid: sid, error: error)
            if activeCall?.id == sid {
                activeCall = nil
            }
            await api.callsReject(account.rawValue, sid: sid, reason: "busy")
            return
        }
        guard let current = activeCall, current.id == sid, current.isLive else {
            // Ended while CallKit was being told.
            log("incoming call ended while CallKit was told", account: account, sid: sid)
            callKit.reportEnded(callID: call.callKitID, reason: .remoteEnded)
            return
        }
        update(sid) { $0.isKnownToCallKit = true }
        watchRing(sid, confirmed: true)
    }

    /// `calls list` on every `ready`: a call the backend still has that
    /// this model does not (a ringing one can still be taken; a live one's
    /// media cannot be recovered and it ends when the backend notices), and
    /// one this model has that the backend lost.
    func recoverCalls(_ account: BareJID) async {
        guard let rows = try? await api.callsList(account.rawValue) else { return }
        if let call = activeCall, call.isLive, call.account == account, !rows.contains(where: { $0.sid == call.id }) {
            log("call lost: the backend no longer lists it", account: account, sid: call.id)
            await finish(sid: call.id, outcome: .failed, reason: "stream lost", failed: true, local: false)
        }
        for row in rows {
            guard let peer = bareJID(row.peer) else { continue }
            if activeCall?.id == row.sid || incomingInFlight.contains(row.sid) { continue }
            let incoming = row.direction == "incoming" || row.direction == "in"
            let video = row.videoLocal || row.videoRemote
            if incoming, row.state == "ringing" {
                await handleIncoming(sid: row.sid, account: account, from: row.peer, video: video)
                continue
            }
            guard !hasLiveCall else { continue }
            let name = await contactName(peer, account: account)
            guard !hasLiveCall else { continue }
            var call = ActiveCall(
                id: row.sid,
                account: account,
                peer: peer,
                name: name,
                direction: incoming ? .incoming : .outgoing,
                video: video,
                state: Self.seededState(row)
            )
            call.isAnswered = call.state == .connecting || call.state == .connected
            call.encryption = row.raw["encryption"].stringValue
            call.trust = call.encryption == "omemo" ? row.raw["omemo_trust"].stringValue : ""
            call.sas = CallSASEmoji.parse(emoji: row.raw["sas_emoji"], names: row.raw["sas_names"])
            call.peerVideoMuted = row.raw["peer_video_muted"].boolValue
            call.peerAudioMuted = row.raw["peer_audio_muted"].boolValue
            call.peerHeld = row.raw["peer_held"].boolValue
            if call.state == .connected {
                call.connectedAt = Date()
            }
            activeCall = call
        }
    }
}

// MARK: - Answering and ending
private extension CallsModel {
    /// `calls accept`, after the permissions; `actionID` is the CallKit
    /// answer action to fulfil, when there is one.
    func acceptCall(actionID: UUID?) async {
        guard let call = activeCall, call.isIncomingRinging else {
            complete(actionID, success: false)
            return
        }
        let permission = await checkPermissions(call.video)
        guard var current = activeCall, current.id == call.id, current.isIncomingRinging else {
            complete(actionID, success: false)
            return
        }
        guard permission.granted else {
            log("answer refused: permission denied", account: current.account, sid: current.id)
            showNotice(String(localized: .callFinishPermission))
            complete(actionID, success: false)
            await api.callsReject(current.account.rawValue, sid: current.id, reason: "decline")
            await finish(sid: current.id, outcome: .declined, reason: "permission denied", failed: false, local: true)
            return
        }
        current.isAnswered = true
        current.state = .connecting
        activeCall = current
        ringWatch.answered(current.id)
        await api.callsAccept(current.account.rawValue, sid: current.id)
        complete(actionID, success: true)
        if !current.isKnownToCallKit || !Self.callKitActivatesAudio {
            await activateAudioOurselves(current)
        }
    }

    /// Through CallKit when it has the call (its end action does the
    /// work), directly otherwise.
    func endActiveCall(_ call: ActiveCall) {
        if call.isKnownToCallKit {
            callKit.requestEnd(call)
        } else {
            Task { [weak self] in
                await self?.endCall(actionID: nil, viaCallKit: false)
            }
        }
    }

    /// `calls reject` for a ringing incoming call, `calls hangup` for the
    /// rest, and the call finished locally at once: a sid the backend has
    /// already forgotten never answers with `Ended`.
    func endCall(actionID: UUID?, viaCallKit: Bool) async {
        guard var call = activeCall, call.isLive else {
            complete(actionID, success: true)
            return
        }
        if viaCallKit {
            call.endedByCallKit = true
            activeCall = call
        }
        let outcome: CallOutcome
        if call.isIncomingRinging {
            await api.callsReject(call.account.rawValue, sid: call.id, reason: "decline")
            outcome = .declined
        } else {
            await api.callsHangup(call.account.rawValue, sid: call.id, reason: "success")
            outcome = call.state == .connected ? .ended : (call.direction == .outgoing ? .unanswered : .declined)
        }
        await finish(sid: call.id, outcome: outcome, reason: "", failed: false, local: true)
        complete(actionID, success: true)
    }

    /// The end of a call, from the backend (`Ended`/`Failed`) or from here
    /// (`local`): the media goes, CallKit is told unless it told us, and
    /// the screen is dismissed for an end nobody needs to read about --
    /// a ringing incoming call that stopped, our own hang-up, a plain
    /// `ended`. A decline, no answer or failure stays up with Close and
    /// Call again.
    func finish(sid: String, outcome: CallOutcome, reason: String, failed: Bool, local: Bool) async {
        ringEnded(sid)
        let pending = pendingVoIPPushes.removeValue(forKey: sid)
        let rang = activeCall?.id == sid
        log("call finished", sid: sid, message: "outcome=\(outcome) reason=\(reason) failed=\(failed) local=\(local) rang=\(rang) pushed=\(pending != nil)")
        if let pending {
            // A ring only the push started, ended before `Incoming`: since
            // libtacky 1.2.21 a call answered or declined on another device
            // (other_device) or retracted (missed) as the archive says at
            // connect, told to CallKit as such.
            pending.timeout?.cancel()
            dropPendingVoIPPush(pending, reason: failed ? .failed : Self.callKitReason(outcome, direction: .incoming))
            if !rang {
                // The backend ended it before any `Incoming`: it judged the
                // propose stale, turned it away as busy or behind a proxy,
                // or read its end from the archive. Which, only its own log
                // says.
                readBackendLog(about: sid)
            }
        }
        guard var call = activeCall, call.id == sid, call.isLive else { return }
        let neverShown = call.direction == .incoming && !call.isAnswered
        call.state = failed ? .failed : .ended
        call.outcome = outcome
        call.endReason = reason
        call.finishedAt = Date()
        call.isLocalVideoAvailable = false
        call.isRemoteVideoAvailable = false
        // a call minimised ends with its bar: no screen comes back over what the user is doing
        let minimised = isMinimised
        activeCall = minimised ? nil : call

        await rtc.closeAll()
        if !call.isKnownToCallKit || !Self.callKitActivatesAudio {
            await rtc.setAudioActiveWithoutCallKit(false)
        }
        if call.isKnownToCallKit, !call.endedByCallKit {
            let endedReason: CXCallEndedReason = failed ? .failed : Self.callKitReason(outcome, direction: call.direction)
            callKit.reportEnded(call, reason: endedReason)
        }
        await onCallOver?()

        if neverShown {
            activeCall = nil
            return
        }
        guard !minimised else { return }
        guard local || outcome == .ended || outcome == .otherDevice else { return }
        cleanupTask?.cancel()
        cleanupTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, self?.activeCall?.id == sid else { return }
            self?.activeCall = nil
        }
    }
}

// MARK: - CallKit
private extension CallsModel {
    /// whether CallKit hands the call its audio session (`didActivate`): on the iPhone and iPad it does; on the
    /// Mac it reports the call but never activates audio, so there the call's audio is ours to switch on and off
    static let callKitActivatesAudio = !ProcessInfo.processInfo.isMacCatalystApp

    /// the call's audio switched on by us, with its mute and speaker
    func activateAudioOurselves(_ call: ActiveCall) async {
        await rtc.setAudioActiveWithoutCallKit(true)
        await rtc.setMuted(call.isMuted)
        _ = await rtc.setSpeaker(call.isSpeakerEnabled)
    }

    func handle(_ event: CallKitController.Event) async {
        switch event {
        case .action(let kind, let callID, let actionID):
            switch kind {
            case .start:
                if let call = activeCall, call.callKitID == callID, call.isLive {
                    update(call.id) { $0.isKnownToCallKit = true }
                    complete(actionID, success: true)
                    if !Self.callKitActivatesAudio { await activateAudioOurselves(call) }
                } else {
                    complete(actionID, success: false)
                }

            case .answer:
                if handlePendingVoIPAction(.answer, callID: callID, actionID: actionID) { return }
                guard activeCall?.callKitID == callID else {
                    complete(actionID, success: false)
                    return
                }
                await acceptCall(actionID: actionID)

            case .end:
                if handlePendingVoIPAction(.end, callID: callID, actionID: actionID) { return }
                guard activeCall?.callKitID == callID else {
                    complete(actionID, success: true)
                    return
                }
                await endCall(actionID: actionID, viaCallKit: true)

            case .mute:
                complete(actionID, success: true)
            }

        case .mute(let callID, let actionID, let muted):
            guard let call = activeCall, call.callKitID == callID else {
                complete(actionID, success: false)
                return
            }
            await rtc.setMuted(muted)
            update(call.id) { $0.isMuted = muted }
            // one CallKit made itself (the lock screen's button): our own toggle has told already
            if call.isMuted != muted, let now = activeCall { tellMuted(now) }
            complete(actionID, success: true)

        case .transactionFailed(let kind, let callID, let message):
            log("CallKit transaction failed", message: "\(kind): \(message)")
            guard let call = activeCall, call.callKitID == callID, call.isLive else { return }
            switch kind {
            case .start:
                // The call goes on without CallKit: our own audio session, our own screen.
                update(call.id) { $0.isKnownToCallKit = false }
                await rtc.setAudioActiveWithoutCallKit(true)

            case .answer:
                await acceptCall(actionID: nil)

            case .end:
                await endCall(actionID: nil, viaCallKit: false)

            case .mute:
                break
            }

        case .actionTimedOut(let kind, let callID):
            if kind == .answer, let sid = pendingVoIPPushes.first(where: { $0.value.callKitID == callID })?.key {
                expirePendingVoIPPush(sid)
                return
            }
            log("CallKit action timed out", message: String(describing: kind))
            // An answer the system gave up on: the call never got through,
            // and one left live here turns every next call away as busy.
            if kind == .answer, let call = activeCall, call.callKitID == callID, call.isLive, call.state != .connected {
                if call.isIncomingRinging {
                    await api.callsReject(call.account.rawValue, sid: call.id, reason: "decline")
                } else {
                    await api.callsHangup(call.account.rawValue, sid: call.id, reason: "general-error")
                }
                await finish(sid: call.id, outcome: .failed, reason: "answer timed out", failed: true, local: true)
            }

        case .audioSession(let enabled):
            await rtc.configureAudioSession(enabled: enabled)
            if enabled, let call = activeCall {
                await rtc.setMuted(call.isMuted)
                _ = await rtc.setSpeaker(call.isSpeakerEnabled)
            }

        case .reset:
            for pending in pendingVoIPPushes.values {
                pending.timeout?.cancel()
                if let answerActionID = pending.answerActionID {
                    callKit.complete(answerActionID, success: false)
                }
            }
            pendingVoIPPushes.removeAll()
            endRings()
            if var call = activeCall, call.isLive {
                call.endedByCallKit = true
                activeCall = call
                if call.isIncomingRinging {
                    await api.callsReject(call.account.rawValue, sid: call.id, reason: "decline")
                } else {
                    await api.callsHangup(call.account.rawValue, sid: call.id, reason: "general-error")
                }
            }
            await rtc.closeAll()
            cleanupTask?.cancel()
            cleanupTask = nil
            activeCall = nil
        }
    }

    /// An answer or end from the system's screen for a call only the VoIP
    /// push has reported yet: remembered until the backend's `Incoming`.
    func handlePendingVoIPAction(_ action: PendingVoIPPush.Action, callID: UUID, actionID: UUID) -> Bool {
        guard
            let sid = pendingVoIPPushes.first(where: { $0.value.callKitID == callID })?.key,
            var pending = pendingVoIPPushes[sid]
        else { return false }

        switch action {
        case .answer:
            if let previous = pending.answerActionID, previous != actionID {
                callKit.complete(previous, success: false)
            }
            let firstAnswer = pending.action != .answer
            pending.action = .answer
            pending.answerActionID = actionID
            ringWatch.answered(sid)
            if firstAnswer {
                // The ring did not open the store; the answer does, and the
                // propose gets the time to arrive that connecting takes. The
                // bound runs from the answer: an opening that never returns
                // must not leave the system's screen connecting for ever.
                pending.timeout?.cancel()
                pending.timeout = Task { [weak self] in
                    try? await Task.sleep(for: Self.answeredPushTimeout)
                    guard !Task.isCancelled else { return }
                    self?.log("answered push: no propose in time", sid: sid)
                    self?.expirePendingVoIPPush(sid)
                }
                if let open = openStoreToAnswer {
                    Task { [weak self] in
                        guard await open() else {
                            self?.expirePendingVoIPPush(sid)
                            return
                        }
                        // The call ended while the store opened: nothing else will lock it.
                        guard let self, !hasLiveCall, incomingInFlight.isEmpty else { return }
                        await onCallOver?()
                    }
                }
            }

        case .end:
            if let answerActionID = pending.answerActionID {
                callKit.complete(answerActionID, success: false)
                pending.answerActionID = nil
            }
            pending.action = .end
            callKit.complete(actionID, success: true)
        }
        pendingVoIPPushes[sid] = pending
        return true
    }

    /// The push rang out without the backend ever seeing the call.
    func expirePendingVoIPPush(_ sid: String) {
        guard let pending = pendingVoIPPushes.removeValue(forKey: sid) else { return }
        log("pushed call dropped: no propose came", sid: sid, message: "action=\(pending.action.map { String(describing: $0) } ?? "none")")
        ringEnded(sid)
        pending.timeout?.cancel()
        dropPendingVoIPPush(pending, reason: pending.action == .answer ? .failed : .unanswered)
        Task { await onCallOver?() }
    }

    func dropPendingVoIPPush(_ pending: PendingVoIPPush?, reason: CXCallEndedReason) {
        guard let pending else { return }
        if let answerActionID = pending.answerActionID {
            callKit.complete(answerActionID, success: false)
        }
        if !pending.isEnded {
            callKit.reportEnded(callID: pending.callKitID, reason: reason)
        }
    }

    func complete(_ actionID: UUID?, success: Bool) {
        guard let actionID else { return }
        callKit.complete(actionID, success: success)
    }
}

// MARK: - The ring's bound (CallRingWatch)
private extension CallsModel {
    func watchRing(_ sid: String, confirmed: Bool) {
        ringWatch.ring(sid, at: now(), confirmed: confirmed)
        scheduleRingWatch()
        Task { [weak self] in await self?.readRingCap() }
    }

    /// A store the ring opened locks again once nothing rings or runs
    /// (`onCallOver` asks whether a call is still live).
    func ringEnded(_ sid: String) {
        ringWatch.ended(sid, at: now())
        scheduleRingWatch()
        Task { [weak self] in await self?.onCallOver?() }
    }

    func endRings() {
        for sid in ringWatch.rings.keys {
            ringWatch.ended(sid, at: now())
        }
        scheduleRingWatch()
    }

    /// One timer, for the ring due first; it lets go of its task before the
    /// work, so a rescheduling on the way does not cancel the reject.
    func scheduleRingWatch() {
        ringWatchTask?.cancel()
        ringWatchTask = nil
        guard let deadline = ringWatch.nextDeadline else { return }
        ringWatchTask = Task { [weak self] in
            try? await Task.sleep(until: deadline, clock: .continuous)
            guard !Task.isCancelled, let self else { return }
            ringWatchTask = nil
            await checkRings()
        }
    }

    /// The rings due: a push nothing confirmed rang out, and so did a call
    /// the backend never ended; the backend is told the latter's ring is
    /// over, as its own ring timer would.
    func checkRings() async {
        for (sid, expiry) in ringWatch.expire(at: now()) {
            log("ring given up", sid: sid, message: String(describing: expiry))
            if pendingVoIPPushes[sid] != nil {
                expirePendingVoIPPush(sid)
                continue
            }
            guard let call = activeCall, call.id == sid, call.isIncomingRinging else { continue }
            await api.callsReject(call.account.rawValue, sid: sid, reason: "timeout")
            await finish(sid: sid, outcome: .missed, reason: "rang out", failed: false, local: true)
        }
        scheduleRingWatch()
    }
}

// MARK: - The peer connection's answers
private extension CallsModel {
    func handle(_ event: WebRTCWrapper.Event) async {
        switch event {
        case .host(let pc, let type, let fields):
            await api.mediaHostEvent(pc: pc, type: type, fields: fields)

        case .localVideo(_, let available):
            if let call = activeCall, call.isLive {
                update(call.id) { $0.isLocalVideoAvailable = available }
            }

        case .camera(_, let mirrored):
            if let call = activeCall, call.isLive, call.isSelfViewMirrored != mirrored {
                update(call.id) { $0.isSelfViewMirrored = mirrored }
            }

        case .remoteVideo(_, let available):
            if let call = activeCall, call.isLive {
                update(call.id) { $0.isRemoteVideoAvailable = available }
            }

        case .cameraAccess(_, let multitasking, let interrupted):
            cameraAccessChanged(multitasking: multitasking, interrupted: interrupted)

        case .diagnostic(let pc, let message, let fields):
            logger.log("[calls]", .info, message, fields.merging(["pc": pc]) { current, _ in current })
        }
    }
}

// MARK: - Helpers
private extension CallsModel {
    func update(_ sid: String, _ mutate: (inout ActiveCall) -> Void) {
        guard var call = activeCall, call.id == sid else { return }
        mutate(&call)
        guard call != activeCall else { return }
        activeCall = call
    }

    func showNotice(_ text: String) {
        notice = text
        noticeTask?.cancel()
        noticeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            self?.notice = nil
        }
    }

    /// The roster name, or the bare JID; the mirror's in the call tier.
    func contactName(_ peer: BareJID, account: BareJID) async -> String {
        await rosterRows(account)
        return callers.name(peer.rawValue, account: account.rawValue) ?? peer.rawValue
    }

    /// A roster item of the account. In the call tier, where the roster
    /// cannot be read, the mirror says; an account whose roster was never
    /// read is let ring, as declining every contact would be worse.
    func isKnownContact(_ peer: BareJID, account: BareJID) async -> Bool {
        if peer == account { return true }
        await rosterRows(account)
        return callers.isKnown(peer.rawValue, account: account.rawValue) ?? true
    }

    /// a burst of roster pushes is one read, maybe two, beside the events and not in their way
    func readRosterSoon(_ account: BareJID) {
        guard rosterReads[account] == nil else {
            rosterReads[account] = true
            return
        }
        rosterReads[account] = false
        Task { [weak self] in
            var again = true
            while again, let model = self {
                await model.rosterRows(account)
                again = model.rosterReads[account] == true
                model.rosterReads[account] = again ? false : nil
            }
        }
    }

    /// `roster get`, the mirror kept with what it answers; nil when the
    /// roster is not served (storage `call`) or the request failed.
    @discardableResult
    func rosterRows(_ account: BareJID) async -> [RosterItem]? {
        guard let rows = try? await api.rosterGet(account.rawValue) else { return nil }
        var mirror = callers
        mirror.set(account: account.rawValue, rows: rows)
        if mirror != callers {
            callers = mirror
            saveCallers()
        }
        return rows
    }

    func saveCallers() {
        do {
            try callers.save(to: callersURL)
        } catch {
            log("caller mirror not saved", error: error)
        }
    }

    /// The backend's own lines about a call (`log read`), into the device
    /// log: a pushed call it ended before ringing says why only there
    /// (calls.tcl HandleJmiPropose: "is N s old; not ringing", "refused:
    /// ... proxy", busy; ObserveArchive: "over in the archive"). Nothing
    /// where no log file is kept (`AppEnvironment.storeOpened` keeps one in
    /// a debug build).
    func readBackendLog(about sid: String) {
        Task { [weak self] in
            guard let self, let tail = try? await api.logRead(lines: 400) else { return }
            let lines = tail.text.split(separator: "\n").filter { $0.contains(sid) }.suffix(12)
            if lines.isEmpty {
                log("backend log says nothing of the call", sid: sid, message: tail.path.isEmpty ? "no log file" : "\(tail.path): \(tail.text.count) chars read")
            }
            for line in lines {
                log("backend log", sid: sid, message: String(line.prefix(400)))
            }
        }
    }

    /// PushKit wants every VoIP push reported as a call: a stranger's is
    /// reported without its name and ended at once, before it rings, and
    /// its propose, should the backend get it, is declined (`handleIncoming`).
    func refuseStrangerPush(sid: String, video: Bool) async {
        log("incoming push from a stranger refused", sid: sid)
        let callID = UUID()
        do {
            try await callKit.reportIncoming(callID: callID, name: "another.im", video: video)
            callKit.reportEnded(callID: callID, reason: .unanswered)
        } catch {
            log("refused push CallKit report failed", sid: sid, error: error)
        }
    }
}

// MARK: - The stranger rule before the ring
extension CallsModel {
    /// With calls from strangers off, a push from someone the server's
    /// roster does not name (mod_apush leaves `name` out) and the mirror
    /// does not list. Nothing known of the account's roster lets it ring.
    func isStrangerPush(_ push: AppCallPush, peer: BareJID) -> Bool {
        guard !allowsCallsFromUnknown, push.name == nil else { return false }
        if !push.account.isEmpty, push.account.lowercased() == peer.rawValue { return false }
        return callers.isKnown(peer.rawValue, account: push.account) == false
    }
}

// MARK: - The ring's length
extension CallsModel {
    /// The store is gone: nothing of its roster stays on the device.
    func forgetCallers() {
        callers = CallerMirror()
        saveCallers()
    }
}

extension CallsModel {
    /// How long a call rings here at most, past which the ring is given up:
    /// libtacky's `offer_timeout` (`CallRingWatch.ringCap`).
    var ringCap: Duration {
        ringWatch.ringCap
    }

    /// `setting get offer_timeout`: how long the backend rings, so the ring
    /// here is bound by the same (`CallRingWatch.ringCap`), kept for a ring
    /// a push starts before the backend can be asked. Read at each ring and
    /// each `ready`; unchanged when the backend cannot answer.
    func readRingCap() async {
        guard let setting = try? await api.settingGet("offer_timeout") else { return }
        let cap = CallRingWatch.ringCap(setting: setting)
        UserDefaults.standard.set(setting, forKey: Self.ringCapKey)
        guard cap != ringWatch.ringCap else { return }
        ringWatch.ringCap = cap
        scheduleRingWatch()
    }
}
