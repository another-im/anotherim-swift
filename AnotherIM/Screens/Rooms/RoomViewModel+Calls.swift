import Foundation

// A Muji call never goes unencrypted without the user's yes (libtacky
// 1.3.0-rc9, the owner's ruling of 2026-11-30; `GroupCallClear`). Two
// questions come out of the room model: a start or join refused as a call
// that could not be encrypted (`clearCallAsk`, asked by the screen that
// started it), and a participant's leg that failed closed mid-call
// (`clearLegAsk`, asked by the group call screen). Written blind on
// 2026-11-30 (TACKY-MIGRATION.md §13).

extension RoomViewModel {
    /// What a refused call would do again with the user's yes.
    enum ClearCallAsk: Equatable {
        case start(video: Bool)
        case join(video: Bool)
    }

    /// The yes to "Call without encryption?": the refused start or join again with `allow_clear`.
    @discardableResult
    func callWithoutEncryption() async -> Bool {
        guard let ask = clearCallAsk else { return false }
        clearCallAsk = nil
        switch ask {
        case .start(let video): return await startCall(video: video, allowClear: true)
        case .join(let video): return await joinCall(video: video, allowClear: true)
        }
    }

    /// A `<Warning>` code `unsealed` in the Muji call we are in: in a call
    /// of three or more the call screen asks (`clearLegAsk`, a yes is
    /// `allowClearInCall()`); in one of two the warning's toast
    /// (`RoomState`'s `callWarning`) says it.
    func noteUnsealedLeg(_ event: GroupCallEvent, raw: TackyEvent) {
        guard case .warning(let callRoom, _) = event, state.call.joined, callRoom == state.call.room, clearLegAsk == nil,
              let warning = raw.decode(TackyTypes.GroupcallWarningEvent.self),
              GroupCallClear.asksMidCall(code: warning.code, kind: warning.kind, count: state.call.count)
        else { return }
        clearLegAsk = warning.nick ?? ""
    }
}
