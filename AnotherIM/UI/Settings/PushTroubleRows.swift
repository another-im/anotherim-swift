import SwiftUI

/// The words for push that does not come, the same in the three places that tell of it.
struct PushTroubleWords: Equatable {
    let title: String
    let line: String
    /// the accounts Try again asks for; empty where asking cannot help
    var refused: [BareJID] = []
}

extension PushTroubleWords {
    private static func title(_ trouble: PushTrouble) -> String {
        if case .callsRefused = trouble {
            return String(localized: "Settings.push.title.calls", defaultValue: "Calls may not arrive while another.im is closed")
        }
        return String(localized: "Settings.push.title", defaultValue: "Messages may not arrive while another.im is closed")
    }

    /// on the account's own page, which names it already
    init(_ trouble: PushTrouble, account: BareJID) {
        title = Self.title(trouble)
        refused = trouble.isRefusal ? [account] : []
        line = switch trouble {
        case .noPush: String(localized: "Settings.push.none", defaultValue: "The server has no push notifications")
        case .refused(let reason): String(localized: "Settings.push.refused", defaultValue: "The server refused notifications: \(reason)")
        case .callsRefused(let reason): String(localized: "Settings.push.refused.calls", defaultValue: "The server refused call notifications: \(reason)")
        }
    }

    /// One warning for every account, in their order: messages refused, a server with no push, then calls refused.
    /// nil when nothing is wrong.
    init?(_ troubles: [BareJID: PushTrouble], accounts: [BareJID]) {
        let failing = accounts.compactMap { account in troubles[account].map { (account: account, trouble: $0) } }
        let without = failing.filter { $0.trouble == .noPush }.map(\.account.rawValue)
        let messages = failing.first { if case .refused = $0.trouble { true } else { false } }
        guard let shown = messages ?? failing.first(where: { $0.trouble == .noPush }) ?? failing.first else { return nil }
        let name = shown.account.rawValue
        title = Self.title(shown.trouble)
        refused = shown.trouble.isRefusal ? failing.filter(\.trouble.isRefusal).map(\.account) : []
        line = switch shown.trouble {
        case .noPush where without.count > 1:
            String(localized: "Settings.push.none.accounts", defaultValue: "The servers of \(without.joined(separator: ", ")) have no push notifications")

        case .noPush:
            String(localized: "Settings.push.none.account", defaultValue: "The server of \(name) has no push notifications")

        case .refused(let reason):
            String(localized: "Settings.push.refused.account", defaultValue: "The server of \(name) refused notifications: \(reason)")

        case .callsRefused(let reason):
            String(localized: "Settings.push.refused.calls.account", defaultValue: "The server of \(name) refused call notifications: \(reason)")
        }
    }
}

struct PushTroubleTriangle: View {
    var body: some View {
        Image(systemName: "exclamationmark.triangle.fill")
            .font(SharedStyle.Fonts.body)
            .foregroundStyle(SharedStyle.Colors.Status.orange)
    }
}

/// Beside Notifications in the settings list, while an account's push does not stand.
struct PushTroubleMark: View {
    @ObservedObject var troubles: PushTroubles
    let accounts: [BareJID]

    var body: some View {
        if accounts.contains(where: { troubles.troubles[$0] != nil }) {
            PushTroubleTriangle()
                .accessibilityLabel(String(localized: "Settings.push.mark", defaultValue: "Needs attention"))
        }
    }
}

/// At the top of Notifications.
struct PushTroubleSection: View {
    @ObservedObject var troubles: PushTroubles
    let accounts: [BareJID]

    var body: some View {
        if let words = PushTroubleWords(troubles.troubles, accounts: accounts) {
            Section {
                PushTroubleRows(troubles: troubles, words: words)
            }
        }
    }
}

/// On an account's page, under its switch.
struct PushTroubleAccountRows: View {
    @ObservedObject var troubles: PushTroubles
    let account: BareJID

    var body: some View {
        if let trouble = troubles.troubles[account] {
            PushTroubleRows(troubles: troubles, words: PushTroubleWords(trouble, account: account))
        }
    }
}

/// What is wrong, and Try again where asking again can help.
private struct PushTroubleRows: View {
    @ObservedObject var troubles: PushTroubles
    let words: PushTroubleWords

    var body: some View {
        KitRow(title: words.title, subtitle: words.line, leading: { PushTroubleTriangle().accessibilityHidden(true) }, trailing: { EmptyView() })
        if !words.refused.isEmpty {
            Button(String(localized: "Settings.push.tryAgain", defaultValue: "Try again")) {
                troubles.tryAgain(words.refused)
            }
            .disabled(words.refused.allSatisfy(troubles.asking.contains))
        }
    }
}
