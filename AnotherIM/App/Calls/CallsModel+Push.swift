import CallKit
import Foundation

// the VoIP pushes, the system's call screen (CallKit) and the ring's bound

extension CallsModel {
    /// A VoIP push reported to CallKit before the backend saw the call; matched to the `calls Incoming` by sid.
    struct PendingVoIPPush {
        enum Action: Equatable {
            case answer
            case end
        }

        let callKitID: UUID
        let peer: BareJID
        /// the account the push was for, "" from a server that does not say
        var account = ""
        /// the push's media had video: the ring says so, as the offer will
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

    /// PushKit woke us for a call: tell CallKit at once, under a UUID the `calls Incoming` with this sid will inherit.
    /// `false` when there is nothing to report (a call already known, one in progress, or one that is over: the same
    /// propose pushed again).
    func reportIncomingVoIPPush(_ push: AppCallPush) async -> Bool {
        let sid = push.sessionID
        if call?.id == sid { return false }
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
        pending.account = push.account
        pendingVoIPPushes[sid] = pending
        do {
            try await callKit.reportIncoming(callID: pending.callKitID, name: push.name ?? callers.name(peer.rawValue, account: push.account) ?? peer.rawValue, video: pending.isVideo)
        } catch {
            pendingVoIPPushes.removeValue(forKey: sid)
            log("incoming push CallKit report failed", sid: sid, error: error)
            return false
        }
        // taken while CallKit was told: by the backend's propose, the call now ringing, or by a call-end push
        guard pendingVoIPPushes[sid] != nil else {
            if call?.id == sid { watchRing(sid, confirmed: true) }
            return true
        }
        watchRing(sid, confirmed: false)
        return true
    }

    /// the push this propose answers, taken off the list and its ring confirmed
    func takePendingVoIPPush(_ sid: String) -> PendingVoIPPush? {
        guard var pending = pendingVoIPPushes.removeValue(forKey: sid) else { return nil }
        pending.timeout?.cancel()
        pending.timeout = nil
        ringWatch.confirm(sid)
        return pending
    }

    func dropAllPendingVoIPPushes() {
        for pending in pendingVoIPPushes.values {
            pending.timeout?.cancel()
            if let answerActionID = pending.answerActionID {
                callKit.complete(answerActionID, success: false)
            }
            if !pending.isEnded {
                callKit.reportEnded(callID: pending.callKitID, reason: .failed)
            }
        }
        pendingVoIPPushes.removeAll()
    }

    /// mod_apush's call-end push for `end.sessionID`: another device of ours answered or declined the call, or the
    /// caller gave up, and this device stops ringing now, whether or not its backend has heard yet. A ring the push
    /// started is ended in CallKit (answered elsewhere, or unanswered for a retract); one the backend reported is taken
    /// off CallKit and the screen, the backend left to end it on the carbon, the archive or its timer (a `<reject/>`
    /// from here would be a decline the user never made). A call already answered here goes on. The sid is
    /// remembered, so a late call push or `Incoming` for it rings nothing.
    ///
    /// True when CallKit still holds a call once the ring is ended (another call, or this one answered here): PushKit
    /// then needs no new report. False when the caller must report one and end it at once.
    func endRingFromPush(_ end: AppCallEndPush) async -> Bool {
        let sid = end.sessionID
        let outcome: CallOutcome = end.reason == .retracted ? .missed : .otherDevice
        log("call-end push", sid: sid, message: end.reason.rawValue)
        if var pending = pendingVoIPPushes.removeValue(forKey: sid) {
            pending.timeout?.cancel()
            pending.timeout = nil
            ringWatch.endedElsewhere(sid, at: now())
            dropPendingVoIPPush(pending, reason: Self.callKitReason(outcome, direction: .incoming))
            if outcome == .missed, pending.action == nil {
                tellMissed(sid: sid, account: end.account.isEmpty ? pending.account : end.account, peer: pending.peer, video: pending.isVideo)
            }
            ringEnded(sid)
            return hasCallKitCall
        }
        ringWatch.endedElsewhere(sid, at: now())
        if let call, call.id == sid, call.isRingingIn {
            // callkit hears the end now and the push's report follows; the legs and the store's lock after
            if call.isKnownToCallKit, !ledger.endedByCallKit {
                callKit.reportEnded(call, reason: Self.callKitReason(outcome, direction: .incoming))
                ledger.endedByCallKit = true
            }
            Task { [weak self] in
                await self?.finish(sid: sid, outcome: outcome, reason: end.reason.rawValue, failed: false, local: false)
            }
        } else {
            ringEnded(sid)
        }
        return hasCallKitCall
    }

    /// A call that rang here is over and nobody answered it, here or on another device: told once
    /// (`onMissedCall`), under the roster's name where the mirror has one. Not one the person declined or
    /// answered, nor a stranger's that never rang; a push that names no account is of no chat to tell it in.
    func tellMissed(sid: String, account: String, peer: BareJID, video: Bool, name: String? = nil) {
        guard !account.isEmpty, let onMissedCall else { return }
        let known = name ?? callers.name(peer.rawValue, account: account) ?? ""
        let ring = MissedRing(sid: sid, account: account, peer: peer.rawValue, video: video, name: known == peer.rawValue ? "" : known)
        Task { await onMissedCall(ring) }
    }

    /// The name a call-end push's placeholder call is reported under, for the Recents entry it leaves: the roster's
    /// (the mirror's, as the backend may be down), else the caller's bare JID.
    func callEndName(_ end: AppCallEndPush) -> String {
        Self.callEndName(end, callers: callers)
    }

    nonisolated static func callEndName(_ end: AppCallEndPush, callers: CallerMirror) -> String {
        let caller = end.caller.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !caller.isEmpty else { return "another.im" }
        return callers.name(caller, account: end.account) ?? caller
    }

    /// A call CallKit is showing: a ring a push reported, or the call in flight it was told of.
    var hasCallKitCall: Bool {
        if pendingVoIPPushes.values.contains(where: { !$0.isEnded }) { return true }
        guard let call, call.isLive else { return false }
        return call.isKnownToCallKit && !ledger.endedByCallKit
    }

    /// With calls from strangers off, a push from someone the server's roster does not name (mod_apush leaves `name`
    /// out) and the mirror does not list. Nothing known of the account's roster lets it ring.
    func isStrangerPush(_ push: AppCallPush, peer: BareJID) -> Bool {
        guard !allowsCallsFromStrangers(account: push.account), push.name == nil else { return false }
        if !push.account.isEmpty, push.account.lowercased() == peer.rawValue { return false }
        return callers.isKnown(peer.rawValue, account: push.account) == false
    }

    /// PushKit wants every VoIP push reported as a call: a stranger's is reported without its name and ended at once,
    /// before it rings, and its propose, should the backend get it, is declined (`handleIncoming`).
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

// MARK: - CallKit
extension CallsModel {
    func handle(_ event: CallKitController.Event) async {
        switch event {
        case .action(let kind, let callID, let actionID):
            await handleCallKitAction(kind, callID: callID, actionID: actionID)

        case .mute(let callID, let actionID, let muted):
            guard let call, call.callKitID == callID else {
                complete(actionID, success: false)
                return
            }
            await rtc.setMuted(muted)
            update(call.id) { $0.isMuted = muted }
            // one CallKit made itself (the lock screen's button): our own toggle has told already
            if call.isMuted != muted, let now = self.call { tellMuted(now) }
            complete(actionID, success: true)

        case .transactionFailed(let kind, let callID, let message):
            log("CallKit transaction failed", message: "\(kind): \(message)")
            guard let call, call.callKitID == callID, call.isLive else { return }
            switch kind {
            case .start:
                // the call goes on without CallKit: our own audio session, our own screen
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
            await callKitActionTimedOut(kind, callID: callID)

        case .audioSession(let enabled):
            await rtc.configureAudioSession(enabled: enabled)
            if enabled, call != nil {
                await applyAudioChoices()
            }

        case .reset:
            await callKitReset()
        }
    }

    func handleCallKitAction(_ kind: CallKitController.ActionKind, callID: UUID, actionID: UUID) async {
        switch kind {
        case .start:
            if let call, call.callKitID == callID, call.isLive {
                update(call.id) { $0.isKnownToCallKit = true }
                complete(actionID, success: true)
                if !Self.callKitActivatesAudio { await activateAudioOurselves() }
            } else {
                complete(actionID, success: false)
            }

        case .answer:
            if handlePendingVoIPAction(.answer, callID: callID, actionID: actionID) { return }
            guard call?.callKitID == callID else {
                complete(actionID, success: false)
                return
            }
            await acceptCall(actionID: actionID)

        case .end:
            if handlePendingVoIPAction(.end, callID: callID, actionID: actionID) { return }
            guard call?.callKitID == callID else {
                complete(actionID, success: true)
                return
            }
            await endCall(actionID: actionID, viaCallKit: true)

        case .mute:
            complete(actionID, success: true)
        }
    }

    func callKitActionTimedOut(_ kind: CallKitController.ActionKind, callID: UUID) async {
        if kind == .answer, let sid = pendingVoIPPushes.first(where: { $0.value.callKitID == callID })?.key {
            expirePendingVoIPPush(sid)
            return
        }
        log("CallKit action timed out", message: String(describing: kind))
        // an answer the system gave up on: the call never got through, and one left live here turns every next call
        // away as busy
        guard kind == .answer, let call, call.callKitID == callID, call.isLive, call.phase != .live else { return }
        if call.isRingingIn {
            await api.callsReject(call.account.rawValue, sid: call.id, reason: "decline")
        } else {
            await api.callsHangup(call.account.rawValue, sid: call.id, reason: "general-error")
        }
        await finish(sid: call.id, outcome: .failed, reason: "answer timed out", failed: true, local: true)
    }

    func callKitReset() async {
        for pending in pendingVoIPPushes.values {
            pending.timeout?.cancel()
            if let answerActionID = pending.answerActionID {
                callKit.complete(answerActionID, success: false)
            }
        }
        pendingVoIPPushes.removeAll()
        endRings()
        if let call, call.isLive {
            ledger.endedByCallKit = true
            if call.isRingingIn {
                await api.callsReject(call.account.rawValue, sid: call.id, reason: "decline")
            } else {
                await api.callsHangup(call.account.rawValue, sid: call.id, reason: "general-error")
            }
        }
        await rtc.closeAll()
        cleanupTask?.cancel()
        cleanupTask = nil
        setCall(nil)
    }

    /// An answer or end from the system's screen for a call only the VoIP push has reported yet: remembered until
    /// the backend's `Incoming`.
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
                // the ring did not open the store; the answer does, and the propose gets the time to arrive that
                // connecting takes. the bound runs from the answer: an opening that never returns must not leave the
                // system's screen connecting for ever
                pending.timeout?.cancel()
                pending.timeout = Task { [weak self] in
                    try? await Task.sleep(for: Self.answeredPushTimeout)
                    guard !Task.isCancelled else { return }
                    self?.log("answered push: no propose in time", sid: sid)
                    self?.expirePendingVoIPPush(sid)
                }
                openStoreForAnswer(sid)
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
        onPersonActed?()
        return true
    }

    func openStoreForAnswer(_ sid: String) {
        guard let open = openStoreToAnswer else { return }
        Task { [weak self] in
            guard await open() else {
                self?.expirePendingVoIPPush(sid)
                return
            }
            // the call ended while the store opened: nothing else will lock it
            guard let self, !hasLiveCall, incomingInFlight.isEmpty else { return }
            await onCallOver?()
        }
    }

    /// `message <Blocked>` with reason `stranger`: the backend refused someone's call or message unanswered. With
    /// the messages closed it tells a stranger's call so and never as `Incoming` (libtacky 1.5), so a ring the push
    /// started for them, the mirror not knowing them yet, stops here and not when nothing has confirmed it. On that
    /// account alone: another may have them as a contact.
    func strangerRefused(_ from: String, account: String) {
        guard let peer = bareJID(from) else { return }
        for (sid, pending) in pendingVoIPPushes where pending.peer == peer && (pending.account.isEmpty || pending.account.lowercased() == account.lowercased()) {
            expirePendingVoIPPush(sid, why: "the backend refused a stranger")
        }
    }

    /// The push rang out without the backend ever seeing the call.
    func expirePendingVoIPPush(_ sid: String, why: String = "no propose came") {
        guard let pending = pendingVoIPPushes.removeValue(forKey: sid) else { return }
        log("pushed call dropped: \(why)", sid: sid, message: "action=\(pending.action.map { String(describing: $0) } ?? "none")")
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
extension CallsModel {
    func watchRing(_ sid: String, confirmed: Bool) {
        ringWatch.ring(sid, at: now(), confirmed: confirmed)
        scheduleRingWatch()
        Task { [weak self] in await self?.readRingCap() }
    }

    /// A store the ring opened locks again once nothing rings or runs (`onCallOver` asks whether a call is still live).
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

    /// One timer, for the ring due first; it lets go of its task before the work, so a rescheduling on the way does
    /// not cancel the reject.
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

    /// The rings due: a push nothing confirmed rang out, and so did a call the backend never ended; the backend is told
    /// the latter's ring is over, as its own ring timer would.
    func checkRings() async {
        for (sid, expiry) in ringWatch.expire(at: now()) {
            log("ring given up", sid: sid, message: String(describing: expiry))
            if pendingVoIPPushes[sid] != nil {
                expirePendingVoIPPush(sid)
                continue
            }
            guard let call, call.id == sid, call.isRingingIn else { continue }
            await api.callsReject(call.account.rawValue, sid: sid, reason: "timeout")
            await finish(sid: sid, outcome: .missed, reason: "rang out", failed: false, local: true)
        }
        scheduleRingWatch()
    }

    /// How long a call rings here at most, past which the ring is given up: libtacky's `offer_timeout`.
    var ringCap: Duration {
        ringWatch.ringCap
    }

    /// `setting get offer_timeout`: how long the backend rings, so the ring here is bound by the same, kept for a ring
    /// a push starts before the backend can be asked. Read at each ring and each `ready`; unchanged when the backend
    /// cannot answer.
    func readRingCap() async {
        guard let setting = try? await api.settingGet("offer_timeout") else { return }
        let cap = CallRingWatch.ringCap(setting: setting)
        UserDefaults.standard.set(setting, forKey: Self.ringCapKey)
        guard cap != ringWatch.ringCap else { return }
        ringWatch.ringCap = cap
        scheduleRingWatch()
    }
}
