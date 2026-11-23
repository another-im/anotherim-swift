import Foundation

/// MUC2 voice channels (HANDBOOK §muc2voice, since libtacky 1.3.0-beta6): a
/// channel of kind `voice` is a standing call on the room's LiveKit, its
/// occupancy a pubsub node anyone who sees the channel can follow without
/// joining. Joining, leaving, the microphone, the camera and the screen are
/// groupcall's on the channel's JID (kind `muc2voice`); deafening, the raised
/// hand and a moderator's actions are `muc2voice`'s. This keeps, per account
/// and channel, the #info form and who is in the call: the `watch` answer
/// first, then every groupcall `<State>` of kind muc2voice. The room page
/// watches its voice channels while it is open (counted) and unwatches them
/// when it closes. anotherim-js `state/muc2-voice.ts`, method for method.
///
/// Written blind on 2026-11-23 (TACKY-MIGRATION.md §10).
@MainActor
final class Muc2VoiceStore: ObservableObject {
    private struct Key: Hashable {
        let owner: BareJID
        let jid: String

        init(_ owner: BareJID, _ jid: String) {
            self.owner = owner
            self.jid = RoomAddress.room(jid)
        }
    }

    /// Our own call in a voice channel, as its last `<State>` said it.
    struct OwnCall: Equatable {
        let owner: BareJID
        let channel: String
        var phase: String
        var occupantID: String
        var muted: Bool
        var deafened: Bool
        var hand: Bool
        var camera: Bool
        var screen: Bool
        /// The media's end-to-end encryption: `none` means the SFU's operator hears everything.
        var e2ee: String
    }

    @Published private(set) var revision: UInt64 = 0
    /// A word for the toast: a refusal, a warning, a move. The view clears it.
    @Published var notice: String?
    /// The voice call we are in (one at a time), nil when none.
    @Published private(set) var ownCall: OwnCall?

    private let runtime: XMPPRuntime?
    private var infos: [Key: TackyTypes.Muc2VoiceInfo] = [:]
    private var asking: Set<Key> = []
    private var failed: [Key: Date] = [:]
    private var occupants: [Key: [Muc2VoiceOccupant]] = [:]
    private var watching: [Key: Int] = [:]
    private var eventsTask: Task<Void, Never>?

    /// How long a failed #info read waits before a redraw asks it again.
    private static let infoRetry: TimeInterval = 60

    init(runtime: XMPPRuntime?) {
        self.runtime = runtime
    }

    deinit {
        eventsTask?.cancel()
    }

    private var api: TackyAPI? { runtime?.api }

    private func changed() {
        revision &+= 1
    }

    // MARK: - Reading

    /// The channel's #info form, asked once (again a minute after a failure); nil until it came.
    func info(_ owner: BareJID, _ jid: String) -> TackyTypes.Muc2VoiceInfo? {
        startEventsIfNeeded()
        let key = Key(owner, jid)
        if let found = infos[key] { return found }
        if !asking.contains(key), Date().timeIntervalSince(failed[key] ?? .distantPast) >= Self.infoRetry {
            Task { await resolve(owner, jid) }
        }
        return nil
    }

    /// Read the #info form now, a failed one too (what a press asks before it joins).
    @discardableResult
    func resolve(_ owner: BareJID, _ jid: String) async -> TackyTypes.Muc2VoiceInfo? {
        guard let api else { return nil }
        let key = Key(owner, jid)
        asking.insert(key)
        defer {
            asking.remove(key)
            changed()
        }
        do {
            let found = try await api.muc2VoiceChannel(owner.rawValue, jid: key.jid)
            infos[key] = found
            failed[key] = nil
            return found
        } catch {
            failed[key] = Date()
            return nil
        }
    }

    /// Who is in the channel's call; nil before the first list.
    func occupants(_ owner: BareJID, _ jid: String) -> [Muc2VoiceOccupant]? {
        occupants[Key(owner, jid)]
    }

    /// Whether we are in the channel's call.
    func isInCall(_ owner: BareJID, _ jid: String) -> Bool {
        guard let ownCall else { return false }
        return ownCall.owner == owner && ownCall.channel == RoomAddress.room(jid)
    }

    // MARK: - Watching the occupancy

    /// Follow a channel's occupancy (the room page, while it is open).
    func watch(_ owner: BareJID, _ jid: String) {
        startEventsIfNeeded()
        let key = Key(owner, jid)
        let count = watching[key] ?? 0
        watching[key] = count + 1
        guard count == 0, let api else { return }
        Task {
            do {
                let rows = try await api.muc2VoiceWatch(owner.rawValue, jid: key.jid)
                guard watching[key] != nil else { return }
                var list = rows.compactMap { Muc2VoiceOccupant($0) }
                // Our own row stays ours while we are in the call.
                if let own = ownCall, own.owner == owner, own.channel == key.jid {
                    list = list.map { row in
                        var row = row
                        row.isSelf = row.occupantID == own.occupantID
                        return row
                    }
                }
                occupants[key] = list
            } catch {
                if watching[key] != nil, occupants[key] == nil { occupants[key] = [] }
            }
            changed()
        }
    }

    /// Stop following it once the last view let go; the list goes with it unless we are in the call.
    func unwatch(_ owner: BareJID, _ jid: String) {
        let key = Key(owner, jid)
        let count = watching[key] ?? 0
        if count > 1 {
            watching[key] = count - 1
            return
        }
        guard count == 1 else { return }
        watching[key] = nil
        if !isInCall(owner, jid) { occupants[key] = nil }
        guard let api else { return }
        Task { try? await api.muc2VoiceUnwatch(owner.rawValue, jid: key.jid) }
    }

    // MARK: - The call

    /// Join the channel's call (groupcall join on its JID), the camera off.
    /// libtacky leaves any other call of the account first (one call on one
    /// microphone, since 1.3.0-beta6). False when refused (said in `notice`).
    func join(_ owner: BareJID, _ jid: String) async -> Bool {
        guard let api else { return false }
        do {
            try await api.groupcallJoin(owner.rawValue, room: RoomAddress.room(jid), video: false)
            return true
        } catch {
            notice = String(localized: "Muc2.voice.joinFailed", defaultValue: "Could not join: \(XMPPError.from(error).message)")
            return false
        }
    }

    func leave(_ owner: BareJID, _ jid: String) async {
        guard let api else { return }
        try? await api.groupcallLeave(owner.rawValue, room: RoomAddress.room(jid))
    }

    /// Our microphone as the others see it (`groupcall set_mute`); the
    /// app's audio follows through `CallsModel`.
    func setMuted(_ owner: BareJID, _ jid: String, _ muted: Bool) async {
        await run { try await $0.groupcallSetMute(owner.rawValue, room: RoomAddress.room(jid), muted: muted) }
    }

    /// Hear nobody, or hear them again.
    func setDeafened(_ owner: BareJID, _ jid: String, _ on: Bool) async {
        await run { try await $0.muc2VoiceSetDeafen(owner.rawValue, jid: RoomAddress.room(jid), on: on) }
    }

    /// Raise or lower our hand on a stage channel.
    func setHand(_ owner: BareJID, _ jid: String, raised: Bool) async {
        await run { try await $0.muc2VoiceSetHand(owner.rawValue, jid: RoomAddress.room(jid), raised: raised) }
    }

    /// Our camera (`groupcall set_video`).
    func setCamera(_ owner: BareJID, _ jid: String, _ on: Bool) async {
        await run { try await $0.groupcallSetVideo(owner.rawValue, room: RoomAddress.room(jid), on: on) }
    }

    /// Watch someone's shared screen, or stop (`groupcall watch_stream`, by occupant id).
    func setWatching(_ owner: BareJID, _ jid: String, occupant: Muc2VoiceOccupant, _ on: Bool) async {
        await run { try await $0.groupcallWatchStream(owner.rawValue, room: RoomAddress.room(jid), occupantID: occupant.occupantID, on: on) }
    }

    /// A moderator's action on a participant; a refusal is said in libtacky's words.
    func moderate(_ owner: BareJID, _ jid: String, occupant: Muc2VoiceOccupant, action: String, value: Bool? = nil, media: String? = nil, to: String? = nil) async {
        await run {
            try await $0.muc2VoiceModerate(
                owner.rawValue, jid: RoomAddress.room(jid), occupantID: occupant.occupantID,
                action: action, value: value, media: media, to: to.map(RoomAddress.room)
            )
        }
    }

    private func run(_ body: (TackyAPI) async throws -> Void) async {
        guard let api else { return }
        do {
            try await body(api)
        } catch {
            notice = XMPPError.from(error).message
        }
    }

    // MARK: - Events

    nonisolated static func wants(_ event: XMPPEvent) -> Bool {
        switch event.kind {
        case .groupCall(.state), .groupCall(.streamWatch), .groupCall(.warning), .muc2(.voiceMoved), .connectionState(.ready):
            return true

        default:
            return false
        }
    }

    private func startEventsIfNeeded() {
        guard eventsTask == nil, let runtime else { return }
        eventsTask = Task { @MainActor [weak self] in
            let events = await runtime.events(where: Muc2VoiceStore.wants)
            for await event in events {
                guard !Task.isCancelled, let self else { return }
                self.handle(event)
            }
        }
    }

    func handle(_ event: XMPPEvent) {
        guard let owner = event.account else { return }
        switch event.kind {
        case .groupCall(.state(let state)) where state.kind == "muc2voice":
            apply(state, owner: owner)

        case .groupCall(.streamWatch(let watch)):
            let key = Key(owner, watch.jid)
            guard var list = occupants[key], let index = list.firstIndex(where: { $0.occupantID == watch.occupantId }) else { return }
            list[index].watching = watch.watching
            list[index].stream = watch.watching ? watch.stream : ""
            occupants[key] = list
            changed()

        case .groupCall(.warning):
            guard let warning = event.raw.decode(TackyTypes.GroupcallWarningEvent.self), warning.kind == "muc2voice" else { return }
            let words = Muc2Rules.voiceWarning(code: warning.code ?? "") ?? warning.reason
            if !words.isEmpty { notice = words }

        case .muc2(.voiceMoved(_, let to)):
            let name = to.isEmpty ? "" : (infos[Key(owner, to)]?.name).flatMap { $0.isEmpty ? nil : $0 } ?? String(to.split(separator: "@").first ?? "")
            notice = to.isEmpty
                ? String(localized: "Muc2.voice.movedOut", defaultValue: "A moderator moved you out of the voice channel")
                : String(localized: "Muc2.voice.moved", defaultValue: "A moderator moved you to \(name)")

        case .connectionState(.ready):
            // A reconnect: the channels that failed to be read may answer now.
            failed = failed.filter { $0.key.owner != owner }
            changed()

        default:
            break
        }
    }

    /// One `<State>` of a voice channel's call: who is in it, and our own call.
    func apply(_ state: TackyTypes.GroupcallStateEvent, owner: BareJID) {
        let key = Key(owner, state.jid)
        let live = state.phase == "joining" || state.phase == "live"
        if live, let mine = state.voice, !mine.occupantId.isEmpty {
            ownCall = OwnCall(
                owner: owner, channel: key.jid, phase: state.phase, occupantID: mine.occupantId,
                muted: state.muted ?? mine.selfMute, deafened: mine.selfDeaf, hand: mine.hand,
                camera: state.camera, screen: state.screen ?? false, e2ee: state.e2ee ?? ""
            )
        } else if state.phase == "ended", ownCall?.owner == owner, ownCall?.channel == key.jid {
            ownCall = nil
        }
        // An ended call says nothing of who stays: the next idle <State> or a watch does.
        if state.phase == "ended" {
            if watching[key] == nil { occupants[key] = nil }
        } else {
            let you = String(localized: "Muc2.voice.you", defaultValue: "You")
            occupants[key] = Muc2Rules.occupants(of: state, before: occupants[key] ?? [], you: you)
        }
        changed()
    }
}
