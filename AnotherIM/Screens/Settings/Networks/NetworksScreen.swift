import SwiftfulRouting
import SwiftUI

/// An account's Networks: the gateways to other networks (XEP-0100) its
/// server lists, linked for this account alone. anotherim-js has them
/// under the account's Service discovery as "Gateways to external networks".
struct NetworksScreen: View {
    @Environment(\.router) private var router
    @EnvironmentObject private var env: AppEnvironment
    @ObservedObject private var list = GatewayList.shared

    let account: BareJID

    var body: some View {
        Form {
            gatewaysSection
        }
        .background(SharedStyle.Colors.Background.light)
        .sharedTopBar(
            title: String(localized: "Networks.title", defaultValue: "Networks"),
            leading: {
                PageBackButton()
            }
        )
        .task {
            await load()
        }
        .refreshable {
            await load()
        }
    }

    private func load() async {
        guard let runtime = try? env.xmppRuntime() else { return }
        await GatewayList.shared.load(account, api: runtime.api)
    }

    private var gatewaysSection: some View {
        SharedSection {
            let gateways = list.gateways(of: account)
            if !list.isLoaded(account) {
                if list.failed.contains(account) {
                    Text(String(localized: "Networks.unreachable", defaultValue: "Couldn’t ask your server"))
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                } else {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                }
            } else if gateways.isEmpty {
                Text(String(localized: "Networks.none", defaultValue: "Your server has no gateways to other networks"))
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
            } else {
                ForEach(gateways) { gateway in
                    row(gateway)
                }
            }
        }
    }

    private func row(_ gateway: GatewayEntry) -> some View {
        SharedListAttributedRow(
            leadingItem: {
                GatewayMark(network: gateway.network, side: SharedStyle.Fonts.element(28))
            },
            title: gateway.title,
            trailingItem: {
                HStack(spacing: SharedStyle.Space.x4) {
                    Text(gateway.statusWord)
                        .font(SharedStyle.Fonts.subheadline)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                    SharedSettingsAccessoryItem(type: .app)
                }
            },
            action: {
                router.showScreen(.push) { _ in
                    GatewayScreen(id: gateway.id)
                        .environmentObject(env)
                }
            }
        )
        .accessibilityIdentifier("networks.\(gateway.jid)")
    }
}

extension GatewayEntry {
    /// How the account stands with it, in a word.
    var statusWord: String {
        guard registers else {
            return String(localized: "Networks.status.server", defaultValue: "Through your server")
        }
        switch registered {
        case true?: return String(localized: "Networks.status.linked", defaultValue: "Linked")
        case false?: return String(localized: "Networks.status.notLinked", defaultValue: "Not linked")
        case nil: return ""
        }
    }
}
