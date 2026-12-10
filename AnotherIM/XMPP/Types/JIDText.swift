import Foundation

/// A JID taken apart as text, for addresses that may not parse as a `BareJID`
/// (master's Core.swift `JIDText`, which the rooms with channels read).
enum JIDText {
    /// Everything before the first `/`.
    static func bare(_ jid: String) -> String {
        jid.firstIndex(of: "/").map { String(jid[..<$0]) } ?? jid
    }

    /// Everything after the first `/`; nil when there is none or it is empty.
    static func resource(_ jid: String) -> String? {
        guard let slash = jid.firstIndex(of: "/") else { return nil }
        let resource = String(jid[jid.index(after: slash)...])
        return resource.isEmpty ? nil : resource
    }

    /// Everything before the first `@`, the whole text without one (a domain).
    static func localpart(_ jid: String) -> String {
        jid.firstIndex(of: "@").map { String(jid[..<$0]) } ?? jid
    }

    /// Everything after the first `@`, the whole text without one.
    static func domain(_ jid: String) -> String {
        jid.firstIndex(of: "@").map { String(jid[jid.index(after: $0)...]) } ?? jid
    }
}
