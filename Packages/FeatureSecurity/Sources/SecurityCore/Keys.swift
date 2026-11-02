import AnotherModels
import Foundation

public extension Array where Element == KeyDevice {
    /// Active first, then by owner and id, so a list reads the same each time.
    func sortedForDisplay() -> [KeyDevice] {
        sorted { lhs, rhs in
            if lhs.active != rhs.active { return lhs.active }
            return (lhs.owner, lhs.device) < (rhs.owner, rhs.device)
        }
    }

    /// The choice every changeable device shares, or nil when they differ: what "Set all" shows.
    var commonTrust: TrustChoice? {
        let choices = Set(compactMap { $0.trust.choice })
        return choices.count == 1 ? choices.first : nil
    }

    /// "Set all" is offered from two changeable devices.
    var canSetAll: Bool { filter(\.isSettable).count >= 2 }
}

/// A QR code of keys, as Conversations and Dino write it (XEP-0147): the
/// account and one `omemo-sid-<device>=<fingerprint>` per key.
public enum VerificationCode {
    /// This device's code, for the other side to scan.
    public static func uri(jid: String, device: Int, fingerprint: String) -> String {
        "xmpp:\(jid)?omemo-sid-\(device)=\(clean(fingerprint))"
    }

    /// The bare address and its keys by device id, or nil for anything else.
    public static func parse(_ text: String) -> (jid: String, keys: [Int: String])? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.lowercased().hasPrefix("xmpp:"), let mark = text.firstIndex(of: "?") else { return nil }
        guard let address = String(text[text.index(text.startIndex, offsetBy: 5)..<mark]).removingPercentEncoding else { return nil }
        let jid = String(address.split(separator: "/", maxSplits: 1).first ?? "").lowercased()
        var keys: [Int: String] = [:]
        for part in text[text.index(after: mark)...].split(separator: ";") {
            guard let part = String(part).removingPercentEncoding, part.lowercased().hasPrefix("omemo-sid-") else { continue }
            let pair = part.dropFirst("omemo-sid-".count).split(separator: "=", maxSplits: 1)
            guard pair.count == 2, let device = Int(pair[0]) else { continue }
            let hex = clean(String(pair[1]))
            if !hex.isEmpty, hex.allSatisfy(\.isHexDigit) { keys[device] = hex }
        }
        return jid.isEmpty || keys.isEmpty ? nil : (jid, keys)
    }

    static func clean(_ hex: String) -> String {
        hex.filter { !$0.isWhitespace }.lowercased()
    }
}

/// What a code held against someone's devices did.
public enum Verification: Hashable, Sendable {
    /// So many of their keys matched and are trusted now.
    case verified(Int)
    /// The code names another address.
    case someoneElse
    /// No key of theirs matches it, or it is no code of keys.
    case noMatch
}
