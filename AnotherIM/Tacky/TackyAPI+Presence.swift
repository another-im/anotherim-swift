import Foundation

// A person's one status and our own presence (anotherim-js protocol/api.ts
// `statusSet`, `statusClear`, `presenceSet`, `presenceShow`), in TackyAPI's
// style: libtacky's `status` module (1.1.7) reads a contact's XEP-0107 mood,
// else a device's presence <status/>, and sets ours as our mood, which
// every device of ours mirrors into its presence.

// MARK: - status (one status per person)

extension TackyAPI {
    /// The one status to show for a JID, ours included: the emoji and the
    /// text apart, both `""` for none.
    func statusGet(_ acc: String, jid: String) async throws -> TackyTypes.Status {
        try await backend.call(TackyWire.Status.get(acc: acc, jid: jid))
    }

    /// Set our one status as our mood; one of the two is needed (`statusClear`
    /// takes it back). A server without PEP refuses, and the error says so.
    func statusSet(_ acc: String, emoji: String, text: String) async throws {
        _ = try await backend.call(TackyWire.Status.set(
            acc: acc,
            emoji: emoji.isEmpty ? nil : emoji,
            text: text.isEmpty ? nil : text
        ))
    }

    /// Take our status back: an empty <mood/>, and every device's presence
    /// status empties with it.
    func statusClear(_ acc: String) async throws {
        _ = try await backend.call(TackyWire.Status.clear(acc: acc))
    }
}

// MARK: - presence (ours)

extension TackyAPI {
    /// Our show, and the status that goes with it: a text of this device's
    /// own when given, else the status follows our mood (`follow_mood`), as
    /// the web's `presenceSet` sends it.
    func presenceSet(_ acc: String, show: String, ownStatus: String) async throws {
        _ = try await backend.call(ownStatus.isEmpty
            ? TackyWire.Presence.set(acc: acc, show: show, followMood: true)
            : TackyWire.Presence.set(acc: acc, show: show, status: ownStatus))
    }
}
