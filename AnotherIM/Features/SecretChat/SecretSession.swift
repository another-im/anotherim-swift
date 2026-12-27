import Foundation

/// where one OTR secret chat stands (anotherim-js state/otr.ts, per chat rather than per store): the row's word until
/// `otr state` answers, then the events. read again after every unlock and reconnect, as libtacky keeps a session in
/// memory only and tells of none it lost
@MainActor
final class SecretSession: ObservableObject {
    enum Phase: Equatable {
        /// they ask, and wait for accept or decline
        case requested
        case awaiting
        /// known, with no session: never answered, or lost with the app's memory
        case plaintext
        case encrypted(TackyTypes.OtrTrust)
        /// encrypted with another key than before: nothing is sent until the person has seen it
        case keyChanged
        case finished(byPeer: Bool)
    }

    /// the verification by a shared secret (SMP); a result stays until it is closed or another run begins
    enum Check: Equatable {
        case none
        case asked(question: String)
        case running, succeeded, failed, aborted

        var isOver: Bool { self == .succeeded || self == .failed || self == .aborted }
    }

    enum Failure: Equatable {
        case noAnswer, unreachable, unreadable
        /// said by the peer's device, in words of its own: not shown, as they could be anything
        case peer

        init(_ text: String) {
            switch text {
            case "no answer from the device": self = .noAnswer
            case "the device could not be reached": self = .unreachable
            case "an unreadable encrypted message arrived; the peer was told": self = .unreadable
            default: self = .peer
            }
        }
    }

    @Published private(set) var state: TackyTypes.OtrStateReply
    @Published private(set) var check = Check.none {
        didSet { if check != .none { isMatched = false } }
    }
    /// the fingerprints were compared and match, until it is closed, a question begins or the key changes
    @Published private(set) var isMatched = false
    @Published private(set) var failure: Failure?
    /// their device went offline: an app that was closed says nothing in the chat itself. the session may live on
    @Published private(set) var isAway = false

    let owner: BareJID
    /// the peer's full jid
    let chat: String

    private let api: @MainActor () -> TackyAPI?
    private var eventsTask: Task<Void, Never>?
    private var stops = 0
    /// moved by every `<State>`: a read that went out before it says what was there before
    private var generation: UInt64 = 0
    /// the contact lets us see their presence
    private let seesThem: Bool
    /// the device was online since we connected
    private var wasOnline = false

    init(owner: BareJID, entry: ChatEntry, api: @escaping @MainActor () -> TackyAPI?) {
        self.owner = owner
        chat = entry.jid
        seesThem = ["to", "both"].contains(entry.subscription)
        self.api = api
        let said = entry.raw["otr_state"]
        state = TackyTypes.OtrStateReply(fromWire: [
            "state": said.stringValue.isEmpty ? "plaintext" : said,
            "trust": entry.raw["otr_trust"],
            "fingerprint_changed": entry.raw["otr_fingerprint_changed"]
        ])
    }

    deinit {
        eventsTask?.cancel()
    }

    var phase: Phase {
        switch state.state {
        case .pending: .requested
        case .awaiting: .awaiting
        case .plaintext: .plaintext
        case .encrypted: state.fingerprintChanged ? .keyChanged : .encrypted(state.trust)
        case .finished: .finished(byPeer: state.by == "peer")
        }
    }

    /// encrypted, with a key the person has seen: any other moment libtacky stores what is written as failed
    var takesWords: Bool {
        if case .encrypted = phase { return true }
        return false
    }

    /// a device that is offline gets nothing, and the server keeps nothing for it
    var canWrite: Bool { takesWords && !isAway }

    func start(runtime: XMPPRuntime) async {
        guard eventsTask == nil else { return }
        let owner = owner
        let chat = chat
        let stopped = stops
        let events = await runtime.events { SecretSession.wants($0, owner: owner, chat: chat) }
        let task = Task { [weak self] in
            for await event in events {
                guard !Task.isCancelled else { return }
                await self?.handle(event)
            }
        }
        guard stopped == stops, eventsTask == nil else {
            task.cancel()
            return
        }
        eventsTask = task
        await read()
        let isConnected = await runtime.state(for: owner) == .ready
        await readPresence(isKnown: seesThem && isConnected)
    }

    /// `start` in a task of its own, which a `stop` that comes before it runs calls off
    func startSoon(runtime: XMPPRuntime) {
        let stopped = stops
        Task { [weak self] in
            guard let self, stopped == stops else { return }
            await start(runtime: runtime)
        }
    }

    func stop() {
        stops += 1
        eventsTask?.cancel()
        eventsTask = nil
    }

    nonisolated static func wants(_ event: XMPPEvent, owner: BareJID, chat: String) -> Bool {
        if case .storageUnlocked(let tier) = event.kind { return tier != "call" }
        guard event.account == owner else { return false }
        switch event.kind {
        case .connectionState(.ready): return true
        case .presenceChanged(let jid): return jid.isEmpty || JIDText.bare(jid).lowercased() == JIDText.bare(chat).lowercased()
        case .otrState(let jid, _), .otrSmp(let jid, _, _), .otrError(let jid, _): return jid == chat
        default: return false
        }
    }

    func handle(_ event: XMPPEvent) async {
        switch event.kind {
        case .otrState(_, let state):
            generation &+= 1
            took(state)

        case .otrSmp(_, let phase, let question):
            switch phase {
            case .asked: check = .asked(question: question)
            case .progress: check = .running
            case .succeeded: check = .succeeded
            case .failed: check = .failed
            case .aborted: check = .aborted
            }

        case .otrError(_, let text):
            failure = Failure(text)

        case .storageUnlocked, .connectionState:
            await read()

        case .presenceChanged(let jid):
            if jid.isEmpty {
                // our own connection is gone, and what we knew of them with it
                wasOnline = false
                isAway = false
            } else {
                await readPresence(isKnown: wasOnline)
            }

        default:
            break
        }
    }

    func read() async {
        let asked = generation
        guard let api = api(), let state = try? await api.otrState(owner.rawValue, jid: chat), asked == generation else { return }
        took(state)
    }

    /// `isKnown`: a device that is not there was, or would have been told of
    private func readPresence(isKnown: Bool) async {
        guard let device = JIDText.resource(chat), let api = api(),
              let online = try? await api.presenceResources(owner.rawValue, jid: JIDText.bare(chat))
        else { return }
        if online[device]?.isOnline == true {
            wasOnline = true
            isAway = false
        } else if isKnown {
            isAway = true
        }
    }

    private func took(_ state: TackyTypes.OtrStateReply) {
        let old = self.state
        self.state = state
        // a result was about the key before: it says nothing of another one, nor of the same one come back held
        if (state.fingerprintChanged && !old.fingerprintChanged) || (!old.fingerprint.isEmpty && state.fingerprint != old.fingerprint) {
            closeCheck()
        }
        if state.state == .awaiting || state.state == .encrypted { failure = nil }
        guard state.state == .encrypted else {
            check = .none
            isMatched = false
            return
        }
        switch state.smp {
        case .asked: check = .asked(question: state.smpQuestion)

        case .running: check = .running

        case .none:
            if !check.isOver { check = .none }
        }
    }

    /// closes a result; a run going on stays
    func closeCheck() {
        if check.isOver { check = .none }
        isMatched = false
    }

    // MARK: Verification

    /// both sides must have typed the same `answer`; an empty question is not sent
    func ask(_ question: String, answer: String) async throws {
        try await running().otrSmpStart(owner.rawValue, jid: chat, secret: Self.trimmed(answer), question: Self.trimmed(question))
    }

    func reply(_ answer: String) async throws {
        try await running().otrSmpRespond(owner.rawValue, jid: chat, secret: Self.trimmed(answer))
    }

    func abortCheck() async throws {
        try await running().otrSmpAbort(owner.rawValue, jid: chat)
    }

    /// `fingerprint` is the one on screen: libtacky refuses it when the key has changed since
    func mark(_ fingerprint: String, verified: Bool) async throws {
        try await running().otrVerify(owner.rawValue, jid: chat, fingerprint: fingerprint, verified: verified)
        isMatched = verified && state.fingerprint == fingerprint
    }

    private func running() throws -> TackyAPI {
        guard let api = api() else { throw XMPPError.notRunning }
        return api
    }

    private static func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func closeFailure() {
        failure = nil
    }
}
