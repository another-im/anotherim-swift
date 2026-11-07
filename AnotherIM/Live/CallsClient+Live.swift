import AnotherModels
import Combine
import Foundation
import SwiftUI

extension CallsClient {
    /// The log over `calls history` of every enabled account, named from
    /// their rosters; the call over `CallsModel` (its published state
    /// bridged), the group call over the `groupcall` events.
    @MainActor
    static func live(_ env: AppEnvironment) -> CallsClient {
        let groups = LiveGroupCall.shared(env)
        let pageSize = 50

        func state() -> CallsState {
            groups.start()
            guard let calls = env.calls else { return CallsState(group: groups.call) }
            var group = groups.call
            group?.muted = calls.isGroupCallMuted
            group?.speaker = calls.isGroupCallSpeakerOn
            let notice = calls.notice.map { CallNotice($0.answering ? .notAnswered : .notPlaced, $0.text) }
            return CallsState(call: calls.activeCall.flatMap(OngoingCall.init), group: group, notice: notice)
        }

        return CallsClient(
            history: { before in
                do {
                    let api = try env.api()
                    var page: [CallItem] = []
                    for account in try await env.accounts() where account.enabled {
                        let owner = account.bareJID
                        let roster = (try? await api.rosterGet(owner.rawValue)) ?? []
                        let names = Dictionary(roster.map { ($0.jid, $0.name) }, uniquingKeysWith: { first, _ in first })
                        let rows = try await api.callsHistory(owner.rawValue, limit: pageSize, before: before?.key)
                        page += rows.compactMap { CallHistoryEntry(owner: owner, message: $0) }.map { CallItem($0, names: names) }
                    }
                    // ponytail: one cursor for every account; two calls of two accounts at the same microsecond at a page's edge lose one.
                    return Array(page.sorted { $0.key > $1.key }.prefix(pageSize))
                } catch {
                    throw XMPPError.from(error)
                }
            },
            historyChanges: {
                AsyncStream { continuation in
                    let task = Task { @MainActor in
                        guard let runtime = try? env.xmppRuntime() else { return continuation.finish() }
                        for await event in await runtime.events() {
                            switch event.kind {
                            case .messageNew(_, let message) where message.call != nil: continuation.yield()
                            case .connectionState(.ready), .rosterChanged: continuation.yield()
                            default: break
                            }
                        }
                        continuation.finish()
                    }
                    continuation.onTermination = { _ in task.cancel() }
                }
            },
            delete: { item in
                do {
                    try await env.api().callsHide(item.peer.account, chat: item.peer.jid, timestamp: item.key)
                } catch {
                    throw XMPPError.from(error)
                }
            },
            // CallsModel refuses a room and a blocked contact, whichever button asked.
            start: { chat, video in
                guard let calls = env.calls, let peer = try? BareJID(chat.jid), let account = try? BareJID(chat.account) else { return }
                Task { await calls.startCall(to: peer, account: account, video: video) }
            },
            state: state,
            stateChanges: {
                AsyncStream { continuation in
                    // objectWillChange fires before the change; the next turn of the main loop reads it done.
                    let changes = env.calls.map { $0.objectWillChange.map { _ in () }.eraseToAnyPublisher() } ?? Empty().eraseToAnyPublisher()
                    let watch = Watch(changes.merge(with: groups.changed)
                        .receive(on: RunLoop.main)
                        .sink { _ in MainActor.assumeIsolated { _ = continuation.yield(state()) } })
                    continuation.onTermination = { _ in watch.cancellable.cancel() }
                }
            },
            perform: { action in
                guard let calls = env.calls else { return }
                let call = calls.activeCall
                switch action {
                case .accept: if let call { calls.accept(sid: call.id) }
                case .decline: if let call { calls.reject(sid: call.id) }
                case .hangUp: calls.hangUp()
                case .callAgain: calls.retry()
                case .close: calls.closeFinished()
                case .mute: if call?.isLive == true { calls.toggleMute() } else { calls.toggleGroupCallMute() }
                case .speaker: if call?.isLive == true { calls.toggleSpeaker() } else { calls.toggleGroupCallSpeaker() }
                case .camera: if call?.isLive == true { calls.toggleVideo() } else { try await groups.toggleCamera() }
                case .switchCamera: calls.switchCamera()
                case .dismissNotice: calls.dismissNotice()
                case .leaveGroup: try await groups.leave()
                }
            },
            // The roster, as New Chat reads it, without its presences: a call is offered to anyone.
            contacts: {
                guard let api = try? env.api(), let accounts = try? await env.reloadAccounts() else { return [] }
                var hits: [ContactHit] = []
                for account in accounts where account.enabled {
                    let owner = account.bareJID.rawValue
                    let blocked = Set((try? await api.blockingList(owner)) ?? [])
                    for item in (try? await api.rosterGet(owner)) ?? [] where item.jid != owner && !blocked.contains(item.jid) {
                        hits.append(ContactHit(id: ChatID(account: owner, jid: item.jid), name: item.name))
                    }
                }
                return hits
            }
        )
    }
}

extension CallVideo {
    /// The call's video as WebRTC draws it; our own mirrored.
    @MainActor
    static func liveView(_ env: AppEnvironment) -> @MainActor @Sendable (CallVideo) -> AnyView {
        { source in
            guard let calls = env.calls else { return AnyView(Color.black) }
            return AnyView(WebRTCRenderView(registry: calls.rendererRegistry, kind: source == .local ? .local : .remote, mirrored: source == .local))
        }
    }
}

/// A subscription a stream's end cancels from any thread (`AnyCancellable.cancel` is safe there).
private final class Watch: @unchecked Sendable {
    let cancellable: AnyCancellable

    init(_ cancellable: AnyCancellable) {
        self.cancellable = cancellable
    }
}

/// The room's call we are in, as the `groupcall` events tell it: `Joined`
/// starts it, its `Left` ends it, anyone coming or going reads who is in it
/// again; a locked store ends it. Mute and speaker are `CallsModel`'s, which
/// holds the audio session.
@MainActor
final class LiveGroupCall {
    private(set) var call: GroupCall?
    let changed = PassthroughSubject<Void, Never>()
    private let env: AppEnvironment
    private var task: Task<Void, Never>?

    private init(_ env: AppEnvironment) {
        self.env = env
    }

    private static var current: LiveGroupCall?

    /// One for the app: the shell's clients are made anew with each client
    /// scope (an unlock), and a new one would not know the call already joined.
    static func shared(_ env: AppEnvironment) -> LiveGroupCall {
        if let current, current.env === env { return current }
        let made = LiveGroupCall(env)
        current = made
        return made
    }

    deinit {
        task?.cancel()
    }

    /// Listen, once.
    func start() {
        guard task == nil, let runtime = try? env.xmppRuntime() else { return }
        task = Task { [weak self] in
            for await event in await runtime.events() {
                guard let self else { return }
                if case .storageLocked = event.kind, call != nil {
                    call = nil
                    changed.send()
                }
                guard let account = event.account?.rawValue, case .groupCall(let change) = event.kind else { continue }
                await self.handle(change, account: account)
            }
        }
    }

    private func handle(_ change: GroupCallEvent, account: String) async {
        switch change {
        case .joined(let room, let chat):
            call = GroupCall(chat: ChatID(account: account, jid: chat.isEmpty ? room : chat), room: room)
            changed.send()
            await refresh()

        case .left(let room, _, _) where room == call?.room:
            call = nil
            changed.send()

        case .peerJoined(let room, _, _, _, _), .peerLeft(let room, _, _, _, _), .changed(let room, _, _, _, _):
            if room == call?.room { await refresh() }

        default:
            break
        }
    }

    private func refresh() async {
        guard let room = call?.room, let account = call?.chat.account else { return }
        guard let rows = try? await env.api().groupcallParticipants(account, room: room), call?.room == room else { return }
        call?.participants = rows.map {
            GroupCall.Participant(nick: $0.nick, jid: $0.jid, leg: GroupCall.Participant.leg(state: $0.state, preparing: $0.preparing, jid: $0.jid), video: $0.video)
        }
        changed.send()
    }

    func toggleCamera() async throws {
        guard let current = call else { return }
        do {
            try await env.api().groupcallSetVideo(current.chat.account, room: current.room, on: !current.cameraOn)
        } catch {
            throw XMPPError.from(error)
        }
        call?.cameraOn = !current.cameraOn
        changed.send()
    }

    func leave() async throws {
        guard let current = call else { return }
        do {
            try await env.api().groupcallLeave(current.chat.account, room: current.room)
        } catch {
            throw XMPPError.from(error)
        }
    }
}

private extension OngoingCall {
    /// What the screen shows of `CallsModel`'s call. On iOS a ringing call
    /// CallKit has not been told of yet is not shown (CallKit rings first).
    init?(_ call: ActiveCall) {
        #if os(iOS)
        if call.isIncomingRinging, !call.isKnownToCallKit { return nil }
        #endif
        let phase: Phase = switch call.state {
        case .calling: .calling
        case .ringing: .ringing
        case .incoming: .incoming
        case .connecting: .connecting
        case .connected: .connected
        case .ended: .ended
        case .failed: .failed
        }
        self.init(
            id: call.id, peer: ChatID(account: call.account.rawValue, jid: call.peer.rawValue), name: call.name,
            outgoing: call.direction == .outgoing, video: call.video, phase: phase, connectedAt: call.connectedAt,
            outcome: call.outcome.flatMap { CallLog.Outcome(rawValue: $0.rawValue) } ?? (call.outcome == .unknown ? .ended : nil),
            reason: call.endReason, warning: call.warning, omemoTrust: call.encryption == "omemo" ? call.trust : nil,
            sas: call.sas.map { OngoingCall.Emoji(emoji: $0.emoji, name: $0.name) }, muted: call.isMuted, speaker: call.isSpeakerEnabled,
            cameraOn: call.isVideoEnabled, localVideo: call.isLocalVideoAvailable, remoteVideo: call.isRemoteVideoAvailable
        )
    }
}

private extension CallItem {
    init(_ entry: CallHistoryEntry, names: [String: String]) {
        let roster = names[entry.peer.rawValue]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let log = entry.call
        self.init(
            id: "\(entry.owner.rawValue) \(entry.message.timestamp)",
            peer: ChatID(account: entry.owner.rawValue, jid: entry.peer.rawValue),
            name: roster.isEmpty ? entry.peer.localpart ?? entry.peer.rawValue : roster,
            date: entry.date,
            log: CallLog(outcome: CallLog.Outcome(rawValue: log.state.rawValue) ?? .ended, outgoing: log.outgoing, video: log.video, duration: Double(log.durationMilliseconds) / 1000),
            key: entry.message.timestamp
        )
    }
}
