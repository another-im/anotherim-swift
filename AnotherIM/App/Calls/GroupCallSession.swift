import Foundation

/// The audio of a group call (GROUPCHATS-SPEC.md §3.7). Its legs are `calls` sessions with a `room`
/// (no `Incoming`/`Outgoing`, no 1:1 call); their media goes through the same `media HostCommand`s,
/// so only the session, CallKit's job in a 1:1 call, is the app's to open here.
@MainActor
final class GroupCallSession: ObservableObject {
    @Published private(set) var isOn = false
    @Published private(set) var isMuted = false
    @Published private(set) var isSpeakerOn = true
    /// The room of the group call holding the session.
    private var room: String?
    private let rtc: WebRTCWrapper
    /// A 1:1 call in flight keeps the session.
    private let oneToOneCallIsLive: () -> Bool

    init(rtc: WebRTCWrapper, oneToOneCallIsLive: @escaping () -> Bool) {
        self.rtc = rtc
        self.oneToOneCallIsLive = oneToOneCallIsLive
    }

    /// The session follows the backend's word, wherever the call was started or answered from and
    /// whether a room screen is open: `Joined` opens it, that call's `Left` closes it (a failed start
    /// never got past `Joined`).
    func handle(_ event: GroupCallEvent) {
        switch event {
        case .joined(let room, _):
            guard !oneToOneCallIsLive() else { return }
            self.room = room
            begin()

        case .left(let room, _, _):
            guard room == self.room else { return }
            self.room = nil
            end()

        default:
            break
        }
    }

    func begin() {
        guard !isOn, !oneToOneCallIsLive() else { return }
        isOn = true
        isMuted = false
        let speaker = isSpeakerOn
        Task { [rtc] in
            await rtc.setAudioActiveWithoutCallKit(true)
            await rtc.setMuted(false)
            _ = await rtc.setSpeaker(speaker)
        }
    }

    func end() {
        guard isOn else { return }
        isOn = false
        Task { [rtc] in
            await rtc.setMuted(false)
            await rtc.setAudioActiveWithoutCallKit(false)
        }
    }

    func toggleMute() {
        guard isOn else { return }
        isMuted.toggle()
        let muted = isMuted
        Task { [rtc] in await rtc.setMuted(muted) }
    }

    func toggleSpeaker() {
        guard isOn else { return }
        isSpeakerOn.toggle()
        let enabled = isSpeakerOn
        Task { [rtc] in _ = await rtc.setSpeaker(enabled) }
    }
}
