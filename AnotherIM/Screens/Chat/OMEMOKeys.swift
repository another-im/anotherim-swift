import Foundation

/// The trust a person gives a key in the OMEMO keys window (anotherim-js
/// trust-list.ts `trustMenuItems`): Verified, Accepted, Not trusted. There
/// is no Undecided to pick: deciding is what the menu is for.
enum OMEMOTrustLevel: String, CaseIterable, Identifiable, Sendable {
    /// Compared with the other person: `omemo trust` trusted.
    case verified
    /// Trusted without a check: `omemo trust` trusted with `blind`.
    case accepted
    /// Refused: `omemo trust` untrusted.
    case untrusted

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .verified: return String(localized: "Omemo.level.verified", defaultValue: "Verified")
        case .accepted: return String(localized: "Omemo.level.accepted", defaultValue: "Accepted")
        case .untrusted: return String(localized: "Omemo.level.untrusted", defaultValue: "Not trusted")
        }
    }

    /// The menu entry's second line.
    var subtitle: String? {
        switch self {
        case .verified: return String(localized: "Omemo.level.verified.sub", defaultValue: "checked by you")
        case .accepted: return String(localized: "Omemo.level.accepted.sub", defaultValue: "trusted, not checked")
        case .untrusted: return nil
        }
    }

    var systemImage: String {
        switch self {
        case .verified: return "checkmark.shield.fill"
        case .accepted: return "shield"
        case .untrusted: return "xmark.shield"
        }
    }
}

/// How a row's trust is coloured: the verified green, the undecided amber,
/// the refused red, the rest the row's own.
enum OMEMOTrustTone: Sendable {
    case good
    case plain
    case pending
    case bad
}

extension OMEMODevice {
    /// The level the menu ticks; nil while undecided or compromised.
    var level: OMEMOTrustLevel? {
        switch trust {
        case .trusted: return verified ? .verified : .accepted
        case .untrusted: return .untrusted
        case .undecided, .compromised: return nil
        }
    }

    /// Whether the trust menu is offered: an active key that is in and has not changed.
    var hasTrustMenu: Bool {
        active && isSettable && hasKey
    }

    /// The word at the row's end (trust-list.ts `trustWord`); an inactive
    /// key reads as Unused unless it was refused.
    var trustWord: String {
        if !active {
            switch trust {
            case .untrusted: return OMEMOTrustLevel.untrusted.title
            case .compromised: return String(localized: "Omemo.trust.compromised", defaultValue: "Compromised – key changed")
            default: return String(localized: "Omemo.trust.unused", defaultValue: "Unused")
            }
        }
        switch trust {
        case .trusted: return (verified ? OMEMOTrustLevel.verified : .accepted).title
        case .undecided: return String(localized: "Omemo.trust.choice.undecided", defaultValue: "Undecided")
        case .untrusted: return OMEMOTrustLevel.untrusted.title
        case .compromised: return String(localized: "Omemo.trust.compromised", defaultValue: "Compromised – key changed")
        }
    }

    /// The shield beside the word (trust-list.ts `shieldFor`): ticked for a
    /// key the user checked, plain for one trusted blindly.
    var shieldSymbol: String {
        if !active {
            return trust == .untrusted || trust.isCompromised ? "xmark.shield" : "clock"
        }
        switch trust {
        case .trusted: return verified ? "checkmark.shield.fill" : "shield"
        case .undecided: return "shield.lefthalf.filled"
        case .untrusted, .compromised: return "xmark.shield"
        }
    }

    var tone: OMEMOTrustTone {
        guard active else { return .plain }
        switch trust {
        case .trusted: return verified ? .good : .plain
        case .undecided: return .pending
        case .untrusted, .compromised: return .bad
        }
    }

    /// The versions it speaks, the row's third word (trust-list.ts `modeWord`).
    var modeWord: String? {
        let modern = profiles.contains("v2")
        let legacy = profiles.contains("legacy")
        switch (modern, legacy) {
        case (true, true): return String(localized: "Omemo.mode.both", defaultValue: "Both")
        case (true, false): return String(localized: "Omemo.mode.modern", defaultValue: "OMEMO 0.9")
        case (false, true): return String(localized: "Omemo.mode.legacy", defaultValue: "OMEMO 0.3 (axolotl)")
        default: return nil
        }
    }

    /// When it was last heard from (views/format.ts `lastSeen`).
    func seenText(now: Date = Date()) -> String {
        guard let lastActive else {
            return String(localized: "Omemo.seen.never", defaultValue: "Not seen yet")
        }
        let age = max(0, now.timeIntervalSince(lastActive))
        if age < 3600 {
            return String(localized: "Omemo.seen.hour", defaultValue: "Last seen within the hour")
        }
        let hours = Int(age / 3600)
        if hours < 24 {
            return String(localized: "Omemo.seen.hours", defaultValue: "Last seen \(hours) hours ago")
        }
        let days = Int(age / 86400)
        if days < 31 {
            return String(localized: "Omemo.seen.days", defaultValue: "Last seen \(days) days ago")
        }
        let date = lastActive.formatted(date: .abbreviated, time: .omitted)
        return String(localized: "Omemo.seen.date", defaultValue: "Last seen on \(date)")
    }
}

extension TackyTypes.OmemoChatState {
    /// the room has not said yet whether it is encrypted, though `enabled` is true: neither padlock is drawn
    var isPending: Bool { reason == "mode_pending" }

    /// a list of the contact's devices is not known, so what is written waits
    var waitsForKeys: Bool { enabled && unknownLists?.isEmpty == false }
}

extension TackyTypes.OmemoRoomStatus {
    /// the same, as `omemo room_status` says it
    var isPending: Bool { reasons.contains("unknown") }

    /// encrypted before and can no longer be: nothing is sent until the user switches encryption off (`room_was_encrypted`)
    var isHeld: Bool { enabled && !eligible && !channel && !isPending }
}

/// The OMEMO keys window's state card (encryption-info.ts `encryptionTitle`
/// and `encryptionReason`), from `omemo chat_state`.
enum OMEMOChatWords {
    /// a key replaced between the question and the answer: nothing was trusted (trust-list.ts `#acceptKey`)
    static var keyChanged: String { String(localized: "Omemo.trust.keyChanged", defaultValue: "The device changed its key. Check the new one") }

    static func title(_ state: TackyTypes.OmemoChatState?) -> String {
        guard let state, !state.isPending else {
            return String(localized: "Omemo.state.checking", defaultValue: "Checking encryption…")
        }
        return state.enabled
            ? String(localized: "Omemo.state.on", defaultValue: "Encrypted with OMEMO")
            : String(localized: "ContactInfo.encryption.off", defaultValue: "Not encrypted")
    }

    /// the one way out of encryption, by the user's own hand: a group's strip, its keys page, the padlock's menu, the question
    static var turnOff: String { String(localized: "Chat.lock.off.confirm", defaultValue: "Disable encryption") }

    static func turnOffMessage(_ status: TackyTypes.OmemoRoomStatus?, waitsForLobbyChoice: Bool = false) -> String {
        guard waitsForLobbyChoice else {
            return status?.isHeld == true
                ? String(
                    localized: "Chat.lock.off.message.held",
                    defaultValue: "Messages here will be sent without end-to-end encryption, readable by the servers they pass through. It can’t be turned back on while the group is open or anonymous"
                )
                : String(
                    localized: "Chat.lock.off.message",
                    defaultValue: "Messages here will be sent without end-to-end encryption, readable by the servers they pass through. You can turn encryption back on from the padlock at any time"
                )
        }
        // libtacky sends what waited for this word alone, and fails what the user's own encryption held (`LobbyNote`)
        return String(
            localized: "Chat.lock.off.message.lobby",
            defaultValue: "Messages here will be sent without end-to-end encryption, readable by the servers they pass through. It can’t be turned back on while the group is open or anonymous. Waiting messages will go out unencrypted or be marked as not sent"
        )
    }

    /// a chat through a bridge: its strip, its encryption page, a group's; a room in the clear: over its composer, in its list
    static var bridged: String { String(localized: "Omemo.bridge.title", defaultValue: "Not end-to-end encrypted") }

    /// why a chat through a bridge is not encrypted (gateway-chat.ts `gatewayExplanation`)
    static func bridge(_ network: ChatNetwork, at gateway: String) -> String {
        network == .bridge
            ? String(localized: "Omemo.bridge.reason.unnamed", defaultValue: "The gateway at \(gateway) reads your messages to pass them on")
            : String(localized: "Omemo.bridge.reason", defaultValue: "The \(network.name) gateway at \(gateway) reads your messages to pass them on")
    }

    /// Why the chat is so; `name` is the contact's.
    static func reason(_ state: TackyTypes.OmemoChatState?, name: String, isOnline: Bool) -> String {
        guard let state, !state.isPending else { return "" }
        switch state.reason {
        case "default" where state.peerSupports == "unknown":
            return String(localized: "Omemo.reason.fetching", defaultValue: "End-to-end encrypted. Fetching their keys")

        case _ where isOnline && state.waitsForKeys:
            return String(localized: "Omemo.reason.waiting", defaultValue: "End-to-end encrypted. Messages wait for \(name)’s keys")

        case "explicit":
            return String(localized: "Omemo.reason.explicit", defaultValue: "End-to-end encrypted, turned on by you")

        case "off_by_user":
            return String(localized: "Omemo.reason.offByUser", defaultValue: "Not encrypted: turned off by you")

        case "peer_unsupported":
            return String(localized: "Omemo.reason.unsupported", defaultValue: "Not encrypted: \(name) doesn’t support OMEMO")

        default:
            return state.enabled
                ? String(localized: "Omemo.reason.on", defaultValue: "End-to-end encrypted")
                : ""
        }
    }
}

/// Keys checked by QR code, as Conversations and Dino write them
/// (verify-keys.ts): `xmpp:JID?omemo-sid-DEVICE=HEX`, one pair per key.
enum OMEMOKeyCode {
    /// The code for this device's key.
    static func uri(jid: String, device: Int, fingerprint: String) -> String {
        "xmpp:\(jid)?omemo-sid-\(device)=\(clean(fingerprint))"
    }

    /// The bare JID and its keys by device id; nil for anything else.
    static func parse(_ text: String) -> (jid: String, keys: [Int: String])? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.lowercased().hasPrefix("xmpp:"), let query = trimmed.firstIndex(of: "?") else { return nil }
        let start = trimmed.index(trimmed.startIndex, offsetBy: 5)
        guard start < query, let address = String(trimmed[start ..< query]).removingPercentEncoding else { return nil }
        let jid = (address.split(separator: "/").first.map(String.init) ?? address).lowercased()
        var keys: [Int: String] = [:]
        for part in trimmed[trimmed.index(after: query)...].split(separator: ";") {
            guard let decoded = String(part).removingPercentEncoding, decoded.lowercased().hasPrefix("omemo-sid-"),
                  let equals = decoded.firstIndex(of: "=") else { continue }
            let id = decoded[decoded.index(decoded.startIndex, offsetBy: 10) ..< equals]
            let hex = clean(String(decoded[decoded.index(after: equals)...]))
            guard let device = Int(id), !hex.isEmpty, hex.allSatisfy(\.isHexDigit) else { continue }
            keys[device] = hex
        }
        return keys.isEmpty ? nil : (jid, keys)
    }

    /// What a scanned code verifies: the devices of `contact` whose key it
    /// names, or nil when the code is somebody else's.
    static func matches(_ text: String, contact: String, devices: [OMEMODevice]) -> [OMEMODevice]? {
        guard let code = parse(text) else { return [] }
        guard code.jid == contact.lowercased() else { return nil }
        return devices.filter { device in
            device.isSettable && device.hasKey && code.keys[device.id] == clean(device.fingerprint)
        }
    }

    static func clean(_ hex: String) -> String {
        hex.filter { !$0.isWhitespace }.lowercased()
    }
}
