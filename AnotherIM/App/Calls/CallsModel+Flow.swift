import CallKit
import Foundation

// a call from its start to its end: placed, rung, answered, ended, and the screen's buttons for it

// MARK: - The screen's buttons
extension CallsModel {
    func makeActions() -> CallActions {
        CallActions(
            accept: { [weak self] in self?.accept() },
            decline: { [weak self] in self?.decline() },
            hangUp: { [weak self] in self?.hangUp() },
            retry: { [weak self] in self?.retry() },
            close: { [weak self] in self?.close() },
            toggleMute: { [weak self] in self?.toggleMute() },
            toggleSpeaker: { [weak self] in self?.toggleSpeaker() },
            toggleCamera: { [weak self] in self?.toggleCamera() },
            flipCamera: { [weak self] in self?.flipCamera() },
            fold: { [weak self] in self?.fold() },
            unfold: { [weak self] in self?.unfold() },
            dismissNotice: { [weak self] in self?.dismissNotice() }
        )
    }

    /// answer the ringing call; through CallKit when it has the call, so the system's own screen agrees
    func accept() {
        guard let call, call.isRingingIn else { return }
        if call.isKnownToCallKit {
            callKit.requestAnswer(call)
        } else {
            Task { [weak self] in await self?.acceptCall(actionID: nil) }
        }
    }

    func decline() {
        guard let call, call.isRingingIn else { return }
        endActiveCall(call)
    }

    /// hang up whatever is in flight (a ringing incoming call is declined)
    func hangUp() {
        guard let call, call.isLive else { return }
        endActiveCall(call)
    }

    /// place the same call again after it ended or failed
    func retry() {
        guard let call, !call.isLive, call.direction == .outgoing else { return }
        cleanupTask?.cancel()
        cleanupTask = nil
        setCall(nil)
        guard call.peer != call.account, claimPlacing() else { return }
        Task { [weak self] in
            _ = await self?.placeClaimedCall(to: call.peer, account: call.account)
        }
    }

    /// take the ended call off the screen
    func close() {
        guard let call, !call.isLive else { return }
        cleanupTask?.cancel()
        cleanupTask = nil
        setCall(nil)
    }

    /// folds the live call into the bar over the app; a ringing call is never folded
    func fold() {
        guard let call, call.isLive, !call.isRingingIn, screen.stage.fold == .open else { return }
        screen.stage.fold = away.systemPiPActive ? .pip : .bar
    }

    func unfold() {
        guard screen.stage.fold != .open else { return }
        screen.stage.fold = .open
    }

    func dismissNotice() {
        noticeTask?.cancel()
        noticeTask = nil
        guard let call, call.notice != nil else { return }
        update(call.id) { $0.notice = nil }
    }

    func toggleMute() {
        guard var call, call.isLive else { return }
        call.isMuted.toggle()
        setCall(call)
        let muted = call.isMuted
        inLane { [rtc] in await rtc.setMuted(muted) }
        tellMuted(call)
        if call.isKnownToCallKit {
            callKit.requestMute(call, muted: muted)
        }
    }

    /// the peer is told what our mute is: once the call has its session, so one muted while it rang is told at `Active`
    func tellMuted(_ call: CallSnapshot) {
        guard call.phase == .live || call.phase == .connecting else { return }
        let muted = call.isMuted
        inLane { [api] in await api.callsSetMute(call.account.rawValue, sid: call.id, muted: muted) }
    }
}

// MARK: - Placing a call
extension CallsModel {
    /// Ask for the microphone, then `calls start`; the `Outgoing` event makes the call. The words for a refusal are
    /// returned, for the screen that asked.
    @discardableResult
    func startCall(to peer: BareJID, account: BareJID) async -> String? {
        guard peer != account else { return nil }
        guard claimPlacing() else {
            return String(localized: .callFinishBusy)
        }
        return await placeClaimedCall(to: peer, account: account)
    }

    /// The slot for one call being placed, taken with no suspension before it: false when a call is in flight or
    /// being placed.
    func claimPlacing() -> Bool {
        guard !hasLiveCall else { return false }
        isPlacingCall = true
        return true
    }

    /// `startCall` past `claimPlacing`, which it lets go of on every way out.
    func placeClaimedCall(to peer: BareJID, account: BareJID) async -> String? {
        defer { isPlacingCall = false }
        guard await microphonePermission() else {
            return String(localized: .callFinishPermission)
        }
        let name = await contactName(peer, account: account)
        pendingOutgoing = PendingOutgoing(account: account, peer: peer, name: name)
        defer { pendingOutgoing = nil }
        do {
            let sid = try await sendStart(account: account, peer: peer)
            // `Outgoing` precedes the reply and has placed the call; if the event was slower than the reply, place it now.
            placeOutgoing(sid: sid, account: account, peer: peer, name: name)
            return nil
        } catch {
            log("call start refused", account: account, sid: nil, error: error)
            return XMPPError.from(error).message
        }
    }

    /// the one place a call is started: as voice, the camera added once it is asked for
    func sendStart(account: BareJID, peer: BareJID) async throws -> String {
        try await api.callsStart(account.rawValue, to: peer.rawValue, video: false)
    }

    func placeOutgoing(sid: String, account: BareJID, peer: BareJID, name: String) {
        if let call {
            guard call.id != sid, !call.isLive else { return }
        }
        cleanupTask?.cancel()
        cleanupTask = nil
        let call = CallSnapshot(
            id: sid, callKitID: UUID(), account: account, peer: peer, name: name, direction: .outgoing, phase: .placing,
            route: currentRoute()
        )
        setCall(call)
        learnGateway(sid, account: account, peer: peer)
        callKit.requestStart(call)
    }
}

// MARK: - The backend's events
extension CallsModel {
    /// The kinds `handle(_: XMPPEvent)` acts on, picked on the runtime: a catch-up's thousands of other events never
    /// wake the calls.
    nonisolated static func wants(_ event: XMPPEvent) -> Bool {
        switch event.kind {
        case .call, .groupCall, .mediaHostCommand, .connectionState(.ready), .rosterChanged, .nickChanged, .accountRemoved:
            true

        case .messageBlocked(_, let reason):
            reason == "stranger"

        default:
            false
        }
    }

    func handle(_ event: XMPPEvent) async {
        switch event.kind {
        case .call(let name, let sid, let args):
            guard let account = event.account else { return }
            await handleCallEvent(name, sid: sid, args: args, account: account)

        case .groupCall(let groupEvent):
            handleGroupCall(groupEvent)

        case .mediaHostCommand(let op, let pc, let args):
            await handleHostCommand(MediaHostCommand(op: op, pc: pc, args: args))

        case .connectionState(.ready):
            guard let account = event.account else { return }
            // beside the events: a call's own must never wait for these answers
            Task { [weak self] in await self?.recoverCalls(account) }
            Task { [weak self] in await self?.readRingCap() }
            readRosterSoon(account)

        case .rosterChanged:
            guard let account = event.account else { return }
            readRosterSoon(account)

        case .nickChanged(let jid):
            guard let account = event.account, callers.unnamed(account: account.rawValue).contains(jid.lowercased()) else { return }
            Task { [weak self] in await self?.readNick(jid, account: account) }

        case .accountRemoved:
            guard let account = event.account else { return }
            callers.remove(account: account.rawValue)
            saveCallers()

        case .messageBlocked(let from, _):
            strangerRefused(from, account: event.account?.rawValue ?? "")

        default:
            break
        }
    }

    /// the one-to-one call's connection (`createPeer` with no room) is the call's, and the call is connecting
    func handleHostCommand(_ command: MediaHostCommand) async {
        let isCallsPeer = command.op == "createPeer" && command.args["room"].stringValue.isEmpty
        if isCallsPeer, let call, call.isLive {
            ledger.pc = command.pc
            if [.placing, .ringingOut].contains(call.phase) {
                update(call.id) { $0.phase = .connecting }
            }
        }
        await rtc.handle(command)
    }

    func handleCallEvent(_ name: String, sid: String, args: JSONValue, account: BareJID) async {
        // a call between two accounts of this device has one sid on both sides: what the other account hears of it
        // (answered on another device of its own) is not this call's
        if let call, call.id == sid, call.account != account {
            log("call event of another account's side", account: account, sid: sid, message: name)
            return
        }
        switch name {
        case "Outgoing":
            guard let peer = bareJID(args["to"].stringValue) else { return }
            if let pending = pendingOutgoing, pending.account == account, pending.peer == peer {
                placeOutgoing(sid: sid, account: account, peer: peer, name: pending.name)
            } else if call == nil {
                let name = await contactName(peer, account: account)
                placeOutgoing(sid: sid, account: account, peer: peer, name: name)
            }

        case "Incoming":
            await handleIncoming(sid: sid, account: account, from: args["from"].stringValue, video: args["video"].boolValue)

        case "Ringing":
            // their device rings. after the connection too: libtacky 1.5 starts the session with a device that
            // answers no propose (`DirectStart`), whose connection is made before it rings
            update(sid) {
                if $0.phase == .placing || ($0.phase == .connecting && $0.direction == .outgoing) { $0.phase = .ringingOut }
            }

        case "Active":
            callBecameActive(sid)

        case "Ended":
            // `Ended` names no reason but `tie-break` (libtacky 1.5: both called at once, and this call gave way to
            // theirs): the record's (stale, busy, proxy, retracted, rang out) is the backend's log's alone.
            log("backend Ended", account: account, sid: sid, message: args["outcome"].stringValue)
            noteEnded(sid)
            let outcome = CallOutcome(wire: args["outcome"].stringValue)
            await finish(sid: sid, outcome: outcome, reason: args["reason"].stringValue, failed: false, local: false)

        case "Failed":
            noteEnded(sid)
            log("backend Failed", account: account, sid: sid, message: AppLogger.word(args["reason"].stringValue))
            await finish(sid: sid, outcome: .failed, reason: args["reason"].stringValue, failed: true, local: false)

        default:
            handleMediaEvent(name, sid: sid, args: args)
        }
    }

    private func noteEnded(_ sid: String) {
        if recoveries > 0 { endedDuringRecovery.insert(sid) }
    }

    func callBecameActive(_ sid: String) {
        guard let call, call.id == sid, call.isLive else { return }
        if ledger.offeredVideo {
            ledger.hasVideoLine = true
        }
        update(sid) {
            $0.phase = .live
            if $0.connectedAt == nil { $0.connectedAt = Date() }
            if self.ledger.offeredVideo { $0.peerMedia.sendsVideo = true }
        }
        guard let live = self.call else { return }
        if live.isKnownToCallKit { callKit.reportConnected(live) }
        if live.isMuted { tellMuted(live) }
        cameraCallLive()
    }

    /// `calls Incoming {sid, from, video}`: the backend has answered the JMI propose with `ringing`; here the call is
    /// refused (unknown caller, busy) or handed to CallKit, in the background too: a push that woke the app leaves its
    /// session up, and the server pushes no further call to a session that is up.
    func handleIncoming(sid: String, account: BareJID, from: String, video: Bool) async {
        guard let peer = bareJID(from) else { return }
        if call?.id == sid { return }
        guard incomingInFlight.insert(sid).inserted else { return }
        defer { incomingInFlight.remove(sid) }

        let pending = takePendingVoIPPush(sid)
        #if DEBUG
            AppPushDiagnosticsStore.recordVoIPJMI("received propose=\(sid) matched=\(pending != nil)")
        #endif
        guard await admitIncoming(sid: sid, account: account, peer: peer, pending: pending) else { return }

        let name = await contactName(peer, account: account)
        guard !endedDuringRecovery.contains(sid) else { return }
        guard !hasLiveCall else {
            log("incoming call turned away as busy", account: account, sid: sid, message: "a call began while the name was read")
            await api.callsReject(account.rawValue, sid: sid, reason: "busy")
            dropPendingVoIPPush(pending, reason: .unanswered)
            ringEnded(sid)
            return
        }
        cleanupTask?.cancel()
        cleanupTask = nil
        let offeredVideo = video || (pending?.isVideo ?? false)
        var call = CallSnapshot(
            id: sid, callKitID: pending?.callKitID ?? UUID(), account: account, peer: peer, name: name,
            direction: .incoming, phase: .ringingIn, route: currentRoute()
        )
        call.isKnownToCallKit = pending != nil
        call.isStranger = callers.isKnown(peer.rawValue, account: account.rawValue) == false
        setCall(call)
        ledger.offeredVideo = offeredVideo
        ledger.toldCallKitVideo = offeredVideo
        learnGateway(sid, account: account, peer: peer)

        if let pending {
            callKit.updateIncoming(call, hasVideo: offeredVideo)
            if pending.action == .answer {
                await acceptCall(actionID: pending.answerActionID)
            }
            return
        }
        do {
            try await callKit.reportIncoming(call, video: offeredVideo)
        } catch {
            log("incoming CallKit report failed", account: account, sid: sid, error: error)
            if self.call?.id == sid { setCall(nil) }
            await api.callsReject(account.rawValue, sid: sid, reason: "busy")
            return
        }
        guard let current = self.call, current.id == sid, current.isLive else {
            log("incoming call ended while CallKit was told", account: account, sid: sid)
            callKit.reportEnded(callID: call.callKitID, reason: .remoteEnded)
            return
        }
        update(sid) { $0.isKnownToCallKit = true }
        watchRing(sid, confirmed: true)
    }

    /// whether the incoming call may ring: not over elsewhere, not a push for someone else, not declined before
    /// its propose came, not a stranger's while those are off, not while another call is on
    func admitIncoming(sid: String, account: BareJID, peer: BareJID, pending: PendingVoIPPush?) async -> Bool {
        if pending == nil, ringWatch.isEndedElsewhere(sid, at: now()) {
            // a call-end push said so first: another device of ours took the call, or the caller gave up, before this
            // backend heard. nothing rings; the backend ends it on the carbon, the archive or its own timer
            log("incoming call already over elsewhere", account: account, sid: sid)
            return false
        }
        if let pending, pending.peer != peer {
            log("incoming push peer mismatch", account: account, sid: sid, message: "\(pending.peer.rawValue) != \(peer.rawValue)")
            dropPendingVoIPPush(pending, reason: .failed)
            ringEnded(sid)
            await api.callsReject(account.rawValue, sid: sid, reason: "decline")
            return false
        }
        if let pending, pending.isEnded {
            log("incoming call declined before its propose came", account: account, sid: sid)
            ringEnded(sid)
            await api.callsReject(account.rawValue, sid: sid, reason: "decline")
            return false
        }
        log("incoming call", account: account, sid: sid, message: "from=\(peer.rawValue) pushed=\(pending != nil) vouched=\(pending?.isVouched ?? false) foreground=\(inFront)")
        if !allowsCallsFromStrangers(account: account.rawValue), !(pending?.isVouched ?? false), !(await isKnownContact(peer, account: account)) {
            log("incoming call from a stranger declined", account: account, sid: sid, message: peer.rawValue)
            await api.callsReject(account.rawValue, sid: sid, reason: "decline")
            dropPendingVoIPPush(pending, reason: .unanswered)
            ringEnded(sid)
            return false
        }
        if hasLiveCall {
            log("incoming call turned away as busy", account: account, sid: sid, message: "a call is live: \(call?.id ?? "a pushed or outgoing one")")
            await api.callsReject(account.rawValue, sid: sid, reason: "busy")
            dropPendingVoIPPush(pending, reason: .unanswered)
            ringEnded(sid)
            return false
        }
        return true
    }

    /// `calls list` on every `ready`: a call the backend still has that this model does not (a ringing one can still
    /// be taken; a live one's media cannot be recovered and it ends when the backend notices), and one this model has
    /// that the backend lost.
    /// The answer may be older than the events beside it: a call begun after the asking is not lost, and one over by
    /// then does not ring.
    func recoverCalls(_ account: BareJID) async {
        let asked = call?.id
        recoveries += 1
        defer {
            recoveries -= 1
            if recoveries == 0 { endedDuringRecovery = [] }
        }
        guard let rows = try? await api.callsList(account.rawValue) else { return }
        if let call, call.id == asked, call.isLive, call.account == account, !rows.contains(where: { $0.sid == call.id }) {
            log("call lost: the backend no longer lists it", account: account, sid: call.id)
            await finish(sid: call.id, outcome: .failed, reason: "stream lost", failed: true, local: false)
        }
        for row in rows {
            guard let peer = bareJID(row.peer) else { continue }
            if call?.id == row.sid || incomingInFlight.contains(row.sid) || endedDuringRecovery.contains(row.sid) { continue }
            let incoming = row.direction == "incoming" || row.direction == "in"
            if incoming, row.state == "ringing" {
                await handleIncoming(sid: row.sid, account: account, from: row.peer, video: row.videoLocal || row.videoRemote)
                continue
            }
            guard !hasLiveCall else { continue }
            let name = await contactName(peer, account: account)
            guard !hasLiveCall, !endedDuringRecovery.contains(row.sid) else { continue }
            setCall(Self.recovered(row, peer: peer, name: name, account: account, route: currentRoute()))
            ledger.hasVideoLine = row.videoLocal
        }
    }
}

// MARK: - Answering and ending
extension CallsModel {
    /// `calls accept`, after the microphone; `actionID` is the CallKit answer action to fulfil, when there is one.
    /// the camera is not asked for: a call is answered with it off, an offered video too
    func acceptCall(actionID: UUID?) async {
        guard let call, call.isRingingIn else {
            complete(actionID, success: false)
            return
        }
        let granted = await microphonePermission()
        guard let current = self.call, current.id == call.id, current.isRingingIn else {
            complete(actionID, success: false)
            return
        }
        onPersonActed?()
        guard granted else {
            log("answer refused: permission denied", account: current.account, sid: current.id)
            showNotice(String(localized: .callFinishPermission))
            complete(actionID, success: false)
            await api.callsReject(current.account.rawValue, sid: current.id, reason: "decline")
            await finish(sid: current.id, outcome: .declined, reason: "permission denied", failed: false, local: true)
            return
        }
        update(current.id) { $0.phase = .connecting }
        ringWatch.answered(current.id)
        await api.callsAccept(current.account.rawValue, sid: current.id)
        complete(actionID, success: true)
        if !current.isKnownToCallKit || !Self.callKitActivatesAudio {
            await activateAudioOurselves()
        }
    }

    /// through CallKit when it has the call (its end action does the work), directly otherwise
    func endActiveCall(_ call: CallSnapshot) {
        if call.isKnownToCallKit {
            callKit.requestEnd(call)
        } else {
            Task { [weak self] in await self?.endCall(actionID: nil, viaCallKit: false) }
        }
    }

    /// `calls reject` for a ringing incoming call, `calls hangup` for the rest, and the call finished locally at once:
    /// a sid the backend has already forgotten never answers with `Ended`.
    func endCall(actionID: UUID?, viaCallKit: Bool) async {
        guard let call, call.isLive else {
            complete(actionID, success: true)
            return
        }
        onPersonActed?()
        if viaCallKit {
            ledger.endedByCallKit = true
        }
        let outcome: CallOutcome
        if call.isRingingIn {
            await api.callsReject(call.account.rawValue, sid: call.id, reason: "decline")
            outcome = .declined
        } else {
            await api.callsHangup(call.account.rawValue, sid: call.id, reason: "success")
            outcome = call.phase == .live ? .ended : (call.direction == .outgoing ? .unanswered : .declined)
        }
        await finish(sid: call.id, outcome: outcome, reason: "", failed: false, local: true)
        complete(actionID, success: true)
    }

    /// The end of a call, from the backend (`Ended`/`Failed`) or from here (`local`): the media goes, CallKit is told
    /// unless it told us, and the screen is dismissed for an end nobody needs to read about -- a ringing incoming call
    /// that stopped, our own hang-up, a plain `ended`. A decline, no answer or failure stays up with Close and Call
    /// again.
    func finish(sid: String, outcome: CallOutcome, reason: String, failed: Bool, local: Bool) async {
        ringEnded(sid)
        let pending = pendingVoIPPushes.removeValue(forKey: sid)
        let rang = call?.id == sid
        log("call finished", sid: sid, message: "outcome=\(outcome) reason=\(AppLogger.word(reason)) failed=\(failed) local=\(local) rang=\(rang) pushed=\(pending != nil)")
        if let pending {
            // a ring only the push started, ended before `Incoming`: answered or declined on another device, or
            // retracted, as the archive says at connect, told to CallKit as such
            pending.timeout?.cancel()
            dropPendingVoIPPush(pending, reason: failed ? .failed : Self.callKitReason(outcome, direction: .incoming))
            if outcome == .missed, pending.action == nil, call?.id != sid {
                tellMissed(sid: sid, account: pending.account, peer: pending.peer, video: pending.isVideo)
            }
        }
        guard var call, call.id == sid, call.isLive else { return }
        let neverShown = call.isRingingIn
        // the caller gave up or the ring ran out. the backend's full session tells of it by itself; its call
        // session, all there is while the messages are closed, does not
        if neverShown, outcome == .missed, call.direction == .incoming {
            tellMissed(sid: sid, account: call.account.rawValue, peer: call.peer, video: ledger.offeredVideo, name: call.systemName)
        }
        call.phase = .ended(CallEnd(outcome: outcome, reason: reason, failed: failed, at: Date()))
        call.isSelfViewRendering = false
        call.isPeerVideoRendering = false
        call.camera = .off
        // a call folded ends with its bar: no screen comes back over what the user is doing
        let folded = screen.stage.fold != .open
        let endedByCallKit = ledger.endedByCallKit
        setCall(folded ? nil : call)

        await rtc.closeAll()
        if !call.isKnownToCallKit || !Self.callKitActivatesAudio {
            await rtc.setAudioActiveWithoutCallKit(false)
        }
        if call.isKnownToCallKit, !endedByCallKit {
            callKit.reportEnded(call, reason: failed ? .failed : Self.callKitReason(outcome, direction: call.direction))
        }
        await onCallOver?()

        if neverShown {
            if self.call?.id == sid { setCall(nil) }
            return
        }
        guard !folded, local || outcome == .ended || outcome == .otherDevice else { return }
        cleanupTask?.cancel()
        cleanupTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, self?.call?.id == sid else { return }
            self?.setCall(nil)
        }
    }

    /// whether CallKit hands the call its audio session (`didActivate`): on the iPhone and iPad it does; on the Mac it
    /// reports the call but never activates audio, so there the call's audio is ours to switch on and off
    static let callKitActivatesAudio = !ProcessInfo.processInfo.isMacCatalystApp

    /// the call's audio switched on by us, with its mute and speaker
    func activateAudioOurselves() async {
        await rtc.setAudioActiveWithoutCallKit(true)
        await applyAudioChoices()
    }

    func applyAudioChoices() async {
        await rtc.setMuted(call?.isMuted ?? false)
        _ = await setSpeakerOverride(ledger.speakerChosen)
        routeChanged()
    }
}
