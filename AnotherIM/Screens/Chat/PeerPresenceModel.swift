import Combine
import Foundation

/// The open contact's presence for the chat header's line (PeerSeen), as
/// anotherim-js's `state/peer-presence.ts` keeps it: `presence get` (the
/// best resource) until `presence resources` answers, then the device used
/// last; asked again on `presence <Changed>`. The chat states (XEP-0085)
/// say whether they are typing or in the chat (`engaged`, state/typing.ts),
/// and the line is redrawn each minute, since "Last seen 3 minutes ago"
/// moves on its own.
@MainActor
final class PeerPresenceModel: ObservableObject {
    @Published private(set) var show = "offline"
    @Published private(set) var status = ""
    @Published private(set) var idleSince: Int64 = 0
    /// Typing now (`composing`).
    @Published private(set) var isComposing = false
    /// When they were last in the chat (`active`, `composing`, `paused`); nil once `inactive` or `gone`.
    @Published private(set) var focusedAt: Date?
    /// Bumped each minute while started, so the line re-reads the clock.
    @Published private(set) var now = Date()

    private let api: () -> TackyAPI?
    private let account: String
    private let jid: String
    private var generation = 0
    private var minuteTask: Task<Void, Never>?

    init(account: String, jid: String, row: ChatEntry?, api: @escaping () -> TackyAPI?) {
        self.account = account
        self.jid = jid.lowercased()
        self.api = api
        // The chat list row's show stands in until the presence module answers.
        if let row {
            show = PeerSeen.show(row.presence)
            idleSince = row.idleSince
        }
    }

    deinit {
        minuteTask?.cancel()
    }

    func start() {
        refresh()
        minuteTask?.cancel()
        minuteTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                guard !Task.isCancelled else { return }
                self?.now = Date()
            }
        }
    }

    func stop() {
        minuteTask?.cancel()
        minuteTask = nil
        generation += 1
    }

    /// `presence <Changed>` for any JID; ours re-reads.
    func presenceChanged(jid changed: String) {
        guard changed.lowercased() == jid else { return }
        refresh()
    }

    /// A chat state from the contact (`message <ChatState>`).
    func chatState(_ state: String) {
        switch state {
        case "active", "composing", "paused": focusedAt = Date()
        case "inactive", "gone": focusedAt = nil
        default: break
        }
        isComposing = state == "composing"
        now = Date()
    }

    /// A message from them ends their typing, with a state of its own or not.
    func messageArrived() {
        isComposing = false
    }

    /// Typing, or in the chat within the last `PeerSeen.activeSeconds`.
    var engaged: Bool {
        if isComposing { return true }
        guard let focusedAt else { return false }
        return now.timeIntervalSince(focusedAt) < PeerSeen.activeSeconds
    }

    var text: String {
        PeerSeen.seenText(show, status: status, idleSince: idleSince, now: now, engaged: engaged)
    }

    var tone: PeerSeen.Tone {
        PeerSeen.tone(PeerSeen.seenShow(show, idleSince: idleSince, now: now, engaged: engaged))
    }

    private func refresh() {
        guard let api = api() else { return }
        generation += 1
        let asked = generation
        Task { [weak self, account, jid] in
            let best = try? await api.presenceGet(account, jid: jid)
            let all = try? await api.presenceResources(account, jid: jid)
            self?.apply(best: best, all: all, generation: asked)
        }
    }

    private func apply(best: TackyPresence?, all: [String: TackyPresence]?, generation asked: Int) {
        guard asked == generation else { return }
        let rows = (all ?? [:])
            .map { PeerSeen.Resource(resource: $0.key, show: PeerSeen.show($0.value.show), status: $0.value.status, idleSince: $0.value.idleSince) }
            .sorted(by: PeerSeen.byLastInteraction)
        // The device in their hand says what they are doing, not the
        // highest priority (byLastInteraction); with none online, the best.
        if let lead = rows.first, lead.show != "offline" {
            show = lead.show
            status = lead.status
            idleSince = lead.idleSince
        } else if let best {
            show = PeerSeen.show(best.show)
            status = best.status
            idleSince = best.idleSince
        }
    }
}
