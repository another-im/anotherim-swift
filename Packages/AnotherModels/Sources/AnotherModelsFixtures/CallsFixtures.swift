import AnotherModels
import Foundation

private struct CallsRefusal: LocalizedError {
    let errorDescription: String?
}

public extension Fixtures {
    /// A call screen's states by name (audio, video, incoming, ended, group); nothing for any other.
    static func callsState(_ name: String?) -> CallsState {
        let alice = ChatID(account: account, jid: Self.alice.jid)
        let sas = [("🐶", "Dog"), ("🔑", "Key"), ("🌵", "Cactus"), ("🎸", "Guitar"), ("🚲", "Bicycle"), ("🍎", "Apple"), ("⚓️", "Anchor")]
            .map { OngoingCall.Emoji(emoji: $0.0, name: $0.1) }
        let since = Date.now.addingTimeInterval(-75)
        switch name {
        case "audio":
            return CallsState(call: OngoingCall(
                id: "sid-audio", peer: alice, name: Self.alice.name, outgoing: true, phase: .connected,
                connectedAt: since, omemoTrust: "trusted", sas: sas
            ))

        case "video":
            return CallsState(call: OngoingCall(
                id: "sid-video", peer: alice, name: Self.alice.name, outgoing: false, video: true, phase: .connected,
                connectedAt: since, omemoTrust: "undecided", localVideo: true, remoteVideo: true
            ))

        case "incoming":
            return CallsState(call: OngoingCall(id: "sid-in", peer: ChatID(account: account, jid: bob.jid), name: bob.name, outgoing: false, video: true, phase: .incoming))

        case "ended":
            return CallsState(call: OngoingCall(id: "sid-end", peer: alice, name: Self.alice.name, outgoing: true, phase: .ended, outcome: .unanswered))

        case "group":
            return CallsState(group: GroupCall(
                chat: ChatID(account: account, jid: "hiking.club@conference.example.org"), room: "call-1@conference.example.org",
                participants: [
                    .init(nick: "Alice", jid: Self.alice.jid, leg: .connected, video: true),
                    .init(nick: "bob", jid: bob.jid, leg: .connecting),
                    .init(nick: "Dima", jid: "dima@example.org", leg: .preparing),
                    .init(nick: "guest42", leg: .unreachable)
                ]
            ))

        default:
            return CallsState()
        }
    }
}

extension CallsClient {
    /// `Fixtures.calls` in memory, five to a page; deleting a call with
    /// someone on `.invalid` is refused; the contacts are `Fixtures.contacts`'
    /// unblocked and two more. The call screen starts at `state`
    /// and follows the actions: hanging up ends the call, closing clears it.
    @MainActor
    // swiftlint:disable:next function_body_length
    public static func fixture(_ state: CallsState = CallsState(), log: [CallItem] = Fixtures.calls) -> CallsClient {
        final class Store: @unchecked Sendable {
            var log: [CallItem] = []
            var state = CallsState()
            var logTicks: [AsyncStream<Void>.Continuation] = []
            var stateTicks: [AsyncStream<CallsState>.Continuation] = []

            func set(_ change: (inout CallsState) -> Void) {
                change(&state)
                stateTicks.forEach { $0.yield(state) }
            }
        }
        let store = Store()
        store.log = log.sorted { $0.key > $1.key }
        store.state = state

        return CallsClient(
            history: { before in
                Array(store.log.filter { item in before.map { item.key < $0.key } ?? true }.prefix(5))
            },
            historyChanges: { AsyncStream { store.logTicks.append($0) } },
            delete: { item in
                guard !item.peer.jid.hasSuffix(".invalid") else { throw CallsRefusal(errorDescription: "The server did not answer.") }
                store.log.removeAll { $0.id == item.id }
            },
            start: { peer, video in
                store.set {
                    $0.call = OngoingCall(id: UUID().uuidString, peer: peer, name: peer.jid, outgoing: true, video: video, phase: .calling)
                }
            },
            state: { store.state },
            stateChanges: { AsyncStream { store.stateTicks.append($0) } },
            perform: { action in
                store.set { state in
                    switch action {
                    case .accept:
                        state.call?.phase = .connected
                        state.call?.connectedAt = .now

                    case .decline, .hangUp:
                        let talked = state.call?.connectedAt != nil
                        state.call?.phase = .ended
                        state.call?.outcome = talked ? .ended : .declined

                    case .callAgain:
                        state.call?.phase = .calling
                        state.call?.outcome = nil

                    case .close:
                        state.call = nil

                    case .mute:
                        if state.call != nil { state.call?.muted.toggle() } else { state.group?.muted.toggle() }

                    case .speaker:
                        if state.call != nil { state.call?.speaker.toggle() } else { state.group?.speaker.toggle() }

                    case .camera:
                        if state.call != nil { state.call?.cameraOn.toggle() } else { state.group?.cameraOn.toggle() }

                    case .switchCamera:
                        break

                    case .dismissNotice:
                        state.notice = nil

                    case .leaveGroup:
                        state.group = nil
                    }
                }
            },
            contacts: {
                Fixtures.contacts.filter { !$0.blocked }.map { ContactHit(id: Fixtures.chat($0.jid), name: $0.name) }
                    + [ContactHit(id: Fixtures.chat("walker@example.org"), name: "Walker Texas"), ContactHit(id: Fixtures.chat("zed@example.org"), name: "")]
            }
        )
    }
}
