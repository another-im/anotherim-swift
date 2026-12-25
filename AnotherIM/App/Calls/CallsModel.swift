import AVFoundation
import CallKit
import Combine
import Foundation
import SwiftUI
import UIKit

/// The one call the app carries, over Tacky's `calls` module.
///
/// The backend owns Jingle, the call state, the ring timers, the SDP and the history row; this model reads its
/// events into `screen.call` (`CallSnapshot`), the one place the call's state is kept, sends the notifies back
/// (`calls accept`, `reject`, `hangup`, `set_video`, `set_mute`), forwards every `media HostCommand` to
/// `WebRTCWrapper` and every one of its answers to `media host_event`, and keeps CallKit and the VoIP pushes in
/// step with all of it. The camera (`CallsModel+Media`) and the pushes (`CallsModel+Push`) have files of their own.
///
/// One call at a time (`CXProviderConfiguration.maximumCallGroups = 1`): a second `Incoming` is refused as busy.
@MainActor
final class CallsModel: ObservableObject {
    /// A `calls start` on its way, so the `Outgoing` that precedes the reply can carry the name.
    struct PendingOutgoing {
        let account: BareJID
        let peer: BareJID
        let name: String
    }

    /// the screen's whole state, and the only copy of the call's
    let screen = CallScreenModel()
    let rendererRegistry: VideoRendererRegistry
    let logger: AppLogger
    let runtime: XMPPRuntime
    let callKit: any CallKitReporting
    let rtc: WebRTCWrapper
    /// the camera's side of the media layer; the tests' fake in its place
    var cameraMedia: any CallCameraMedia

    /// what of the call is not on screen: its connection, what the engine and CallKit were told
    var ledger = CallLedger()
    var runtimeTask: Task<Void, Never>?
    var callKitTask: Task<Void, Never>?
    var rtcTask: Task<Void, Never>?
    var routeTask: Task<Void, Never>?
    var stageWatch: AnyCancellable?
    var cleanupTask: Task<Void, Never>?
    var noticeTask: Task<Void, Never>?
    var cameraTimeout: Task<Void, Never>?
    /// the notifies and the media steps, one after another in the order they were made
    var lane: Task<Void, Never>?
    var pendingVoIPPushes: [String: PendingVoIPPush] = [:]
    var pendingOutgoing: PendingOutgoing?
    /// the app in front; away, the system stops the camera unless it can run on there (`CallCameraAway`)
    var inFront = UIApplication.shared.applicationState != .background
    var away = CallCameraAway()
    var isScreenKeptAwake = false
    var isProximityMonitored = false
    /// The rings no event may be left to stop (`CallRingWatch`), on `now`.
    var ringWatch = CallRingWatch()
    var ringWatchTask: Task<Void, Never>?
    let now: () -> ContinuousClock.Instant
    /// The roster for the call tier, which cannot read it (`CallerMirror`).
    var callers: CallerMirror
    let callersURL: URL?
    /// A `calls start` is being prepared: the one call's slot, taken before the first suspension so a second tap
    /// finds it busy.
    var isPlacingCall = false
    /// The sids `handleIncoming` is working on: the `Incoming` event and a `ready`'s `calls list` bring the same call
    /// at once, and a second pass across the first's suspensions would turn it away as busy.
    var incomingInFlight: Set<String> = []
    /// `recoverCalls` out now, and the calls over since: its answer may still hold them
    var recoveries = 0
    var endedDuringRecovery: Set<String> = []
    /// the accounts whose roster is being read, true when a push came meanwhile and it is read once more
    var rosterReads: [BareJID: Bool] = [:]

    /// The system's idle timer; the tests' in its place.
    var setScreenAwake: @MainActor (Bool) -> Void = { UIApplication.shared.isIdleTimerDisabled = $0 }
    /// The system's proximity sensor; the tests' in its place.
    var setProximityMonitored: @MainActor (Bool) -> Void = { UIDevice.current.isProximityMonitoringEnabled = $0 }
    /// Where the system sends the sound now; the tests' in its place.
    var audioOutputs: @MainActor () -> [AVAudioSession.Port] = { AVAudioSession.sharedInstance().currentRoute.outputs.map(\.portType) }
    /// The loudspeaker on or off, true when it was applied; the tests' in its place.
    var setSpeakerOverride: (Bool) async -> Bool
    /// The microphone and the camera asked for; the tests' answers in place of the system's.
    var microphonePermission: () async -> Bool = { await CallPermissions.microphone() }
    /// the network of the gateway a peer is behind (`GatewayDomains`), nil for none
    var gatewayNetwork: (_ peer: BareJID, _ account: BareJID, _ api: TackyAPI) async -> ChatNetwork? = { peer, account, api in
        await GatewayDomains.shared.gateway(of: peer.rawValue, acc: account.rawValue, api: api)
    }
    /// nil once the camera may be used, else why not
    var cameraPermission: () async -> CallCameraRefusal? = { await CallPermissions.camera() }
    /// How long the camera waits for the peer's word on its video before it gives up: past the engine's own 30 s.
    var cameraPendingLimit: Duration = .seconds(40)

    /// Opens a locked store for a call the person answered from a push (`AppEnvironment.unlockToAnswer`); false
    /// when it could not.
    var openStoreToAnswer: (() async -> Bool)?
    /// A call is over (or a pushed one rang out): a store a call opened on the lock screen is locked again.
    var onCallOver: (() async -> Void)?
    /// The person answered, declined or hung up; never a ring that ran out or was ended elsewhere.
    var onPersonActed: (() -> Void)?
    /// A call rang here and nobody answered: the caller gave up, or it rang out (`LocalNotices.missedCall`).
    var onMissedCall: ((MissedRing) async -> Void)?

    /// A call that rang on this device and was not answered, on any.
    struct MissedRing: Equatable, Sendable {
        let sid: String
        let account: String
        let peer: String
        let video: Bool
        /// the roster's name for the caller, "" for none
        let name: String
    }

    /// From an answer to the call's propose arriving: the store opened, the accounts connected, the archive caught up.
    static let answeredPushTimeout: Duration = .seconds(30)
    /// libtacky's `offer_timeout` as last read (`readRingCap`), for a ring a push starts before the backend can be asked.
    static let ringCapKey = "calls.offerTimeout"

    // MARK: - Group calls (GROUPCHATS-SPEC.md §3.7)

    /// Whether a group call holds the audio session. Its legs are `calls` sessions with a `room` (no
    /// `Incoming`/`Outgoing`); their media goes through the same `media HostCommand`s, so only the session,
    /// CallKit's job in a 1:1 call, is the app's to open here.
    @Published private(set) var isInGroupCall = false
    @Published private(set) var isGroupCallMuted = false
    @Published private(set) var isGroupCallSpeakerOn = true
    /// The room of the group call holding the session.
    var groupCallRoom: String?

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
        let rtc = WebRTCWrapper(registry: registry)
        self.rtc = rtc
        cameraMedia = rtc
        setSpeakerOverride = { await rtc.setSpeaker($0) }
        screen.video = CallVideoViews(
            peer: { AnyView(WebRTCRenderView(registry: registry, kind: .remote, mirrored: false)) },
            mine: { AnyView(WebRTCRenderView(registry: registry, kind: .local, mirrored: $0)) }
        )
        screen.actions = makeActions()
        stageWatch = screen.$stage.dropFirst().removeDuplicates().sink { [weak self] stage in
            MainActor.assumeIsolated { self?.stageChanged(stage) }
        }
    }

    deinit {
        runtimeTask?.cancel()
        callKitTask?.cancel()
        rtcTask?.cancel()
        cleanupTask?.cancel()
        noticeTask?.cancel()
        cameraTimeout?.cancel()
        ringWatchTask?.cancel()
        routeTask?.cancel()
        for pending in pendingVoIPPushes.values {
            pending.timeout?.cancel()
        }
    }

    var api: TackyAPI {
        runtime.api
    }

    /// the call on screen
    var call: CallSnapshot? {
        screen.call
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
                await self?.handleMedia(event)
            }
        }
        routeTask = Task { @MainActor [weak self] in
            for await _ in NotificationCenter.default.notifications(named: AVAudioSession.routeChangeNotification) {
                self?.routeChanged()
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
        dropAllPendingVoIPPushes()
        pendingOutgoing = nil
        await terminateActiveCall()
        endRings()
    }

    func setForeground(_ foreground: Bool) {
        inFront = foreground
        syncCamera()
    }

    /// `calls_from_strangers` of the accounts read, kept in the mirror so a push before the next read rings by it;
    /// an account not listed keeps what it had
    func setCallsFromStrangers(_ byAccount: [String: Bool]) {
        var mirror = callers
        for (account, on) in byAccount {
            mirror.callsFromStrangers[account.lowercased()] = on
        }
        guard mirror != callers else { return }
        callers = mirror
        saveCallers()
    }

    func allowsCallsFromStrangers(account: String) -> Bool {
        callers.letsStrangersRing(account: account)
    }

    /// End whatever is in flight, now: the account is going away or the store is locking. The backend is told,
    /// CallKit is told, the screen is cleared.
    func terminateActiveCall() async {
        guard let call else {
            await rtc.closeAll()
            return
        }
        if call.isLive {
            if call.isRingingIn {
                await api.callsReject(call.account.rawValue, sid: call.id, reason: "decline")
            } else {
                await api.callsHangup(call.account.rawValue, sid: call.id, reason: "success")
            }
            if call.isKnownToCallKit, !ledger.endedByCallKit {
                callKit.reportEnded(call, reason: .failed)
            }
        }
        await rtc.closeAll()
        if !call.isKnownToCallKit || !Self.callKitActivatesAudio {
            await rtc.setAudioActiveWithoutCallKit(false)
        }
        cleanupTask?.cancel()
        cleanupTask = nil
        setCall(nil)
    }

    // MARK: - The call's state, published only when it changes

    func setCall(_ new: CallSnapshot?) {
        let old = screen.call
        guard new != old else { return }
        if new?.id != old?.id {
            ledger = CallLedger()
            cameraTimeout?.cancel()
            cameraTimeout = nil
            if screen.stage != CallStage() {
                screen.stage = CallStage()
            }
        }
        screen.call = new
        callChanged(stage: screen.stage)
    }

    func update(_ sid: String, _ mutate: (inout CallSnapshot) -> Void) {
        guard var call, call.id == sid else { return }
        mutate(&call)
        setCall(call)
    }

    /// Every change of the call passes here, its end too, so nothing it holds on outlives it.
    func callChanged(stage: CallStage) {
        keepScreenAwake(stage: stage)
        monitorProximity()
        syncCamera()
        syncCallKitVideo()
    }

    func stageChanged(_ stage: CallStage) {
        keepScreenAwake(stage: stage)
    }

    /// The notifies and the media steps run in the order they were asked for.
    func inLane(_ work: @escaping @MainActor () async -> Void) {
        let previous = lane
        lane = Task { @MainActor in
            await previous?.value
            await work()
        }
    }

    // MARK: - Group calls

    /// The session follows the backend's word, wherever the call was started or answered from and whether a room
    /// screen is open: `Joined` opens it, that call's `Left` closes it (a failed start never got past `Joined`).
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

/// What the model keeps of the one call besides what the screen shows; a new call starts a new one.
struct CallLedger {
    /// the call's peer connection, from the engine's `createPeer`
    var pc: String?
    /// the end came through a CallKit action, so CallKit is not told again
    var endedByCallKit = false
    /// the incoming call's offer had video: the ring said so, and the call has a video line from the start
    var offeredVideo = false
    /// the session has a video line we may send on: the engine is told our camera's word on it (`set_video`)
    var hasVideoLine = false
    /// what the engine was last told of our camera; nil: nothing, which it takes as on
    var toldCamera: Bool?
    /// what the media layer was last told to capture
    var cameraWanted = false
    /// our own offer of video is out, its `Renegotiated` to come
    var offerOut = false
    /// our offer was crossed by the peer's: the camera is asked for again once the peer's renegotiation is over
    var retryAfterPeers = false
    /// what CallKit was last told of video
    var toldCallKitVideo = false
    /// the loudspeaker chosen, by the user or by the camera turned on
    var speakerChosen = false
}

// MARK: - A call in flight
extension CallsModel {
    /// The account of the call in flight; the one whose session must stay up in the background.
    var activeAccount: BareJID? {
        guard let call, call.isLive else { return nil }
        return call.account
    }

    /// A call in flight, a 1:1 or a group call: a second is refused as busy.
    var hasLiveCall: Bool {
        hasLiveOneToOneCall || isInGroupCall
    }

    /// Waits while a call the backend has just told of is on its way to the ring (`handleIncoming` reads the
    /// caller's name and asks CallKit first), so whoever is about to drop the sessions or lock the store sees it
    /// as the live call it becomes, or as refused. Bounded: an answer that never comes holds nobody.
    func incomingDecided(within limit: Duration = .seconds(5)) async {
        let end = ContinuousClock.now + limit
        while !incomingInFlight.isEmpty, ContinuousClock.now < end {
            do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
        }
    }

    /// a call the person answered or placed, not one that only rings here
    var isPersonInCall: Bool {
        if isInGroupCall || pendingOutgoing != nil || isPlacingCall { return true }
        if pendingVoIPPushes.values.contains(where: { $0.action == .answer }) { return true }
        return call.map { $0.isLive && !$0.isRingingIn } ?? false
    }

    var hasLiveOneToOneCall: Bool {
        if pendingVoIPPushes.values.contains(where: { !$0.isEnded }) { return true }
        if pendingOutgoing != nil || isPlacingCall { return true }
        return call?.isLive ?? false
    }
}
