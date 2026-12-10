import Foundation

// A Muji call never goes unencrypted without the user's yes (`GroupCallClear`). Two questions come out
// of the room model: a start or join refused as a call that could not be encrypted (`clearCallAsk`,
// asked by the screen that started it), and a participant's leg that failed closed mid-call
// (`clearLegAsk`, asked by the group call screen).

extension RoomViewModel {
    /// what a refused call would do again with the user's yes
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

    /// A `<Warning>` code `unsealed` in the Muji call we are in: in a call of three or more the call
    /// screen asks (`clearLegAsk`); in one of two the warning's toast says it.
    func noteUnsealedLeg(_ event: GroupCallEvent) {
        guard case .warning(let callRoom, _, let code, let kind, let nick) = event, state.call.joined, callRoom == state.call.room,
              clearLegAsk == nil, GroupCallClear.asksMidCall(code: code, kind: kind, count: state.call.count)
        else { return }
        clearLegAsk = nick
    }
}
