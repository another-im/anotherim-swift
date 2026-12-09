import SwiftUI

/// Our own presence and our one status (anotherim-js state/own-presence.ts
/// and views/presence-sheet.ts): the show we chose, and the status -- an
/// emoji, a text, or both -- published as the account's one status
/// (libtacky's `status set`: our XEP-0107 mood, which every device of ours
/// mirrors into its presence <status/>, so a contact sees the same words
/// whichever of our devices set them, and Gajim, Conversations, Monal and
/// the rest read them too). A server that takes no mood gets the line the
/// old way, as this device's own status. Clear status takes it back.
/// Nothing is set while the account is offline: the mood could not go
/// out, and the fallback would leave this device with a status of its own.
@MainActor
final class OwnStatusModel: ObservableObject {
    /// The shows a person can choose, in the web sheet's order (its Offline
    /// is the account's Disable here, on the same page).
    static let shows = ["available", "chat", "away", "xa", "dnd"]

    /// The emoji the sheet offers, in the order it shows them (one-status.ts `STATUS_EMOJI`).
    static let emoji = [
        "🙂", "😎", "🤔", "😴", "🤒", "🎉",
        "💼", "🏠", "🚗", "✈️", "🌴", "🏖️",
        "🍽️", "☕", "🎧", "📚", "🎮", "🏃",
        "🎄", "❤️", "🔕", "📵", "🚧", "🗓️"
    ]

    @Published private(set) var show = "available"
    @Published private(set) var emoji = ""
    @Published private(set) var text = ""
    @Published private(set) var isWorking = false
    @Published var errorMessage: String?

    let acc: String
    private let api: () -> TackyAPI?
    private let isOnline: () async -> Bool

    init(acc: String, api: @escaping () -> TackyAPI?, isOnline: @escaping () async -> Bool = { true }) {
        self.acc = acc
        self.api = api
        self.isOnline = isOnline
    }

    /// The line the account page shows: the status, else the show in words.
    var line: String {
        let status = ChatPeerPresence.joined(emoji: emoji, text: text)
        return status.isEmpty ? Self.showText(show) : status
    }

    var hasStatus: Bool {
        !emoji.isEmpty || !text.isEmpty
    }

    /// `presence own` for the show, `status get` for our one status.
    func load() async {
        guard let api = api() else { return }
        if let own = try? await api.presenceOwn(acc), let value = own["show"].string {
            show = Self.shows.contains(value) ? value : "available"
        }
        if let one = try? await api.statusGet(acc, jid: acc), one.raw.object != nil {
            emoji = one.emoji
            text = one.text
        }
    }

    /// `status <Changed>` for us, from this device or another.
    func apply(_ event: TackyTypes.StatusChangedEvent) {
        guard (event.jid ?? "").caseInsensitiveCompare(acc) == .orderedSame else { return }
        emoji = event.emoji ?? ""
        text = event.text ?? ""
    }

    func apply(_ event: TackyTypes.PresenceOwnEvent) {
        guard let value = event.show else { return }
        show = Self.shows.contains(value) ? value : "available"
    }

    /// The one status first (our mood), then the show with the status
    /// following it (own-presence.ts `#publish`); nothing to take back
    /// sends no empty <mood/>. Shown at once, put back on a refusal; a
    /// clear the server refuses is said, since the old line still stands.
    func set(show: String, emoji: String, text: String) async -> Bool {
        guard !isWorking, let api = api() else { return false }
        guard await isOnline() else {
            errorMessage = String(localized: "Presence.offline", defaultValue: "Connect to set your status")
            return false
        }
        let newEmoji = emoji.trimmingCharacters(in: .whitespacesAndNewlines)
        let newText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let had = hasStatus
        let before = (self.show, self.emoji, self.text)
        (self.show, self.emoji, self.text) = (show, newEmoji, newText)
        isWorking = true
        errorMessage = nil
        defer { isWorking = false }
        do {
            if newEmoji.isEmpty, newText.isEmpty, had {
                do {
                    try await api.statusClear(acc)
                } catch {
                    // No mood taken (no PEP): the line was this device's
                    // own, which this presence takes back. A refused clear
                    // leaves the mood standing (the show went): said.
                    try await api.presenceSet(acc, show: show, ownStatus: "")
                    if let one = try? await api.statusGet(acc, jid: acc), !one.emoji.isEmpty || !one.text.isEmpty {
                        (self.emoji, self.text) = (one.emoji, one.text)
                        errorMessage = XMPPError.from(error).message
                        return false
                    }
                    return true
                }
            } else if !newEmoji.isEmpty || !newText.isEmpty {
                do {
                    try await api.statusSet(acc, emoji: newEmoji, text: newText)
                } catch {
                    // The server took no mood (no PEP, or it refused): the
                    // line is this device's own status, as it was before.
                    try await api.presenceSet(acc, show: show, ownStatus: ChatPeerPresence.joined(emoji: newEmoji, text: newText))
                    return true
                }
            }
            try await api.presenceSet(acc, show: show, ownStatus: "")
            return true
        } catch {
            (self.show, self.emoji, self.text) = before
            errorMessage = XMPPError.from(error).message
            return false
        }
    }

    /// A show in words (peer-presence.ts `showText`).
    static func showText(_ show: String) -> String {
        switch show {
        case "chat":
            return String(localized: "Presence.show.chat", defaultValue: "Free to chat")

        case "away":
            return String(localized: .contactInfoPresenceAway)

        case "xa":
            return String(localized: .contactInfoPresenceExtendedAway)

        case "dnd":
            return String(localized: .contactInfoPresenceDoNotDisturb)

        default:
            return String(localized: .contactsPresenceOnline)
        }
    }
}
