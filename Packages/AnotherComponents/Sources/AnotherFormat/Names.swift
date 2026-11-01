import Foundation

/// The avatar tone a JID gets: FNV-1a 64 over its UTF-8, as the old UI
/// (`SharedStyle.Avatar`) did, so nobody's colour changes.
public func avatarIndex(of jid: String, count: Int) -> Int {
    var hash: UInt64 = 14_695_981_039_346_656_037
    for byte in jid.utf8 {
        hash ^= UInt64(byte)
        hash &*= 1_099_511_628_211
    }
    return Int(hash % UInt64(count))
}

/// One or two letters for an avatar without a picture: the first letters of
/// the first two words ("Ann Lee" → "AL"), or of a JID's local part.
public func initials(of name: String) -> String {
    let local = name.split(separator: "@").first.map(String.init) ?? name
    let words = local.split { !$0.isLetter && !$0.isNumber }
    return words.prefix(2).compactMap(\.first).map { String($0).uppercased() }.joined()
}

/// The name a peer goes by, the first one there is: what the user called them,
/// their nick in the room, their vCard's, their address's local part.
public func displayName(roster: String? = nil, nick: String? = nil, vcard: String? = nil, jid: String) -> String {
    for name in [roster, nick, vcard] {
        if let name = name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty { return name }
    }
    let local = jid.split(separator: "@").first.map(String.init) ?? ""
    return local.isEmpty ? jid : local
}

/// An unread count as a badge shows it.
public func badgeText(_ count: Int) -> String {
    count > 99 ? "99+" : String(count)
}

/// A key's fingerprint in groups of eight, lowercase, without separators.
public func fingerprintGroups(_ hex: String) -> [String] {
    let clean = hex.lowercased().filter(\.isHexDigit)
    return stride(from: 0, to: clean.count, by: 8).map {
        let start = clean.index(clean.startIndex, offsetBy: $0)
        return String(clean[start..<(clean.index(start, offsetBy: 8, limitedBy: clean.endIndex) ?? clean.endIndex)])
    }
}

/// The SF Symbol for a file of this MIME type.
public func fileSymbol(mime: String) -> String {
    let type = mime.lowercased()
    switch true {
    case type.hasPrefix("image/"): return "photo"
    case type.hasPrefix("video/"): return "film"
    case type.hasPrefix("audio/"): return "waveform"
    case type == "application/pdf": return "doc.richtext"
    case type.contains("zip") || type.contains("compressed") || type.contains("tar"): return "doc.zipper"
    case type.hasPrefix("text/"): return "doc.text"
    default: return "doc"
    }
}
