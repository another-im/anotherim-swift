import Foundation

/// The rules of an MLS channel for the app (MLS-API.md; anotherim-js
/// `protocol/mls-channel.ts`): what makes a channel one, what its state
/// means for the composer and the lock, what a refusal's first line says.
/// Pure, so the tests read it without a backend.
enum MlsChannelRules {
    /// The requirement that makes a MUC2 channel an MLS one.
    static let namespace = "https://ns.another.im/mls/1"

    /// What the composer and the lock show for a channel's state.
    enum Gate: Equatable, Sendable {
        /// Not an MLS channel: a plain room's rules.
        case plain
        /// Joining or verifying its devices: sends wait.
        case waiting
        /// In the group, every device vouched: sends go, sealed.
        case ready
        /// An unverified device is in the group: sends paused.
        case compromised
        /// Out of the group (left, removed, failed, never in): "Join again".
        case out(reason: String)
    }

    /// Whether a channel's requirements make it an MLS channel.
    static func isMls(requires: [String]?) -> Bool {
        (requires ?? []).contains(namespace)
    }

    /// Whether a chat row is an MLS channel's (its flag, else its requirements).
    static func isMls(muc2Mls: Bool?, requires: [String]?) -> Bool {
        muc2Mls == true || isMls(requires: requires)
    }

    static func gate(_ status: TackyTypes.MlsChannelStatus?) -> Gate {
        guard let status else { return .waiting }
        switch status.state {
        case "off": return .plain
        case "joining", "verifying": return .waiting
        case "ready": return .ready
        case "compromised": return .compromised
        case "left", "removed", "failed", "none": return .out(reason: status.state)
        default: return .waiting
        }
    }

    /// Whether the composer may send now.
    static func maySend(_ status: TackyTypes.MlsChannelStatus?) -> Bool {
        switch gate(status) {
        case .plain, .ready: return true
        default: return false
        }
    }

    /// The features a refusal's text names (`missing_features` or
    /// `no_muc_face` on the first line, one feature a line after it); nil
    /// for any other refusal.
    static func missingFeatures(inRefusal text: String) -> [String]? {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard let first = lines.first, first == "missing_features" || first == "no_muc_face" else { return nil }
        return Array(lines.dropFirst()).filter { !$0.isEmpty }
    }

    /// Devices by person, ours first, then by JID; an unvouched device of
    /// nobody (its credential names no JID) last.
    static func grouped(_ devices: [TackyTypes.MlsChannelDevice], me: String) -> [(jid: String, devices: [TackyTypes.MlsChannelDevice])] {
        let byJID = Dictionary(grouping: devices, by: \.jid)
        let order = byJID.keys.sorted { a, b in
            if a == me { return true }
            if b == me { return false }
            if a.isEmpty { return false }
            if b.isEmpty { return true }
            return a < b
        }
        return order.map { ($0, (byJID[$0] ?? []).sorted { $0.device < $1.device }) }
    }
}
