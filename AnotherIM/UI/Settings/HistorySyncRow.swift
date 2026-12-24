import SwiftUI

/// The account page's row for the history its devices share: the switch, and under it where the fetching stands.
/// Nothing until the switch is read.
struct HistorySyncRow: View {
    @ObservedObject var sync: HistorySync
    let account: BareJID

    var body: some View {
        if let isOn = sync.on[account] {
            SettingsToggleRow(
                icon: .history,
                title: String(localized: "History.switch", defaultValue: "Share history between my devices"),
                subtitle: Self.subtitle(isOn ? sync.line(account) : nil),
                isOn: Binding(get: { isOn }, set: { value in Task { await sync.set(account, on: value) } })
            )
        }
    }

    static func subtitle(_ line: HistoryLine?) -> String {
        switch line {
        case nil:
            String(localized: "History.switch.subtitle", defaultValue: "Only with devices you verified")

        case .verify:
            String(localized: "History.line.verify", defaultValue: "Verify another device to get older messages")

        case .outdated(let name):
            String(localized: "History.line.outdated", defaultValue: "Update the app on \(name) to share history with it")

        case .fetching(let done, let total):
            if total > 0 {
                String(localized: "History.line.fetchingCount", defaultValue: "Fetching encrypted history… \(done) of \(total) chats")
            } else {
                String(localized: "History.line.fetching", defaultValue: "Fetching encrypted history…")
            }

        case .current:
            String(localized: "History.line.current", defaultValue: "Up to date")
        }
    }
}
