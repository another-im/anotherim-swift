import SwiftfulRouting
import SwiftUI

/// One gateway: how the account stands with it, Link… or Unlink….
struct GatewayScreen: View {
    @Environment(\.router) private var router
    @EnvironmentObject private var env: AppEnvironment
    @ObservedObject private var list = GatewayList.shared

    let id: String
    @State private var asksUnlink = false
    @State private var unlinking = false
    @State private var errorMessage: String?
    @State private var commands: [TackyAPI.AdhocCommand] = []

    var body: some View {
        Form {
            if let entry = list.entry(id) {
                SharedSection {
                    GatewayHeader(entry: entry)
                }
                .listRowBackground(Color.clear)

                linkSection(entry)

                if !commands.isEmpty {
                    commandsSection(entry)
                }
            }
        }
        .background(SharedStyle.Colors.Background.light)
        .sharedTopBar(
            title: title,
            leading: {
                PageBackButton()
            }
        )
        .task {
            guard let entry = list.entry(id), let api else { return }
            if entry.commands {
                let all = (try? await api.adhocList(entry.account.rawValue, jid: entry.jid)) ?? []
                // linking by registration is Link… and Unlink… already
                commands = entry.registers ? all.filter { !["register", "unregister"].contains($0.node) } : all
            }
            if entry.registers {
                await list.readRegistration(entry, api: api)
            }
        }
        .confirmationDialog(
            String(localized: "Networks.unlink.question", defaultValue: "Unlink \(title)?"),
            isPresented: $asksUnlink,
            titleVisibility: .visible
        ) {
            Button(String(localized: "Networks.unlink", defaultValue: "Unlink"), role: .destructive) {
                unlink()
            }
            Button(.globalCancel, role: .cancel) {}
        } message: {
            Text(String(
                localized: "Networks.unlink.message",
                defaultValue: "Its contacts leave your contact list. Chats stay"
            ))
        }
        .alert(
            .globalError,
            isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
        ) {
            Button(.globalOk, role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private var title: String {
        list.entry(id)?.title ?? ""
    }

    private var api: TackyAPI? {
        try? env.api()
    }

    /// What the gateway lets the account do by its ad-hoc commands (XEP-0050):
    /// how a gateway without registration links, and its own settings.
    private func commandsSection(_ entry: GatewayEntry) -> some View {
        SharedSection(String(localized: "Networks.commands", defaultValue: "Commands")) {
            ForEach(commands, id: \.node) { command in
                SharedListAttributedRow(
                    iconName: "terminal",
                    title: command.name.isEmpty ? command.node : command.name,
                    actionIconType: .app,
                    action: {
                        let api = api
                        router.showScreen(.sheet) { _ in
                            GatewayCommandSheet(command: command, account: entry.account, api: api)
                        }
                    }
                )
            }
        }
    }

    @ViewBuilder
    private func linkSection(_ entry: GatewayEntry) -> some View {
        if entry.registers {
            SharedSection {
                SharedListAttributedRow(
                    leadingItem: { SharedSettingsItemSystemIcon(iconName: "link") },
                    title: String(localized: "Networks.status", defaultValue: "Status"),
                    trailingItem: {
                        if entry.registered == nil {
                            ProgressView()
                        } else {
                            Text(entry.statusWord)
                                .font(SharedStyle.Fonts.subheadline)
                                .foregroundStyle(SharedStyle.Colors.Text.sub)
                        }
                    }
                )
                if entry.isLinked {
                    SharedListAttributedRow(
                        iconName: "personalhotspot.slash",
                        title: String(localized: "Networks.unlink.action", defaultValue: "Unlink…"),
                        role: .destructive,
                        action: {
                            asksUnlink = true
                        }
                    )
                    .disabled(unlinking)
                } else {
                    SharedListAttributedRow(
                        iconName: "personalhotspot",
                        title: String(localized: "Networks.link.action", defaultValue: "Link…"),
                        actionIconType: .app,
                        action: {
                            let api = api
                            router.showScreen(.sheet) { _ in
                                GatewayLinkSheet(entry: entry, api: api)
                            }
                        }
                    )
                    .disabled(entry.registered == nil)
                }
            }
        } else {
            SharedSection(
                header: EmptyView(),
                footer: Text(entry.commands
                    ? String(localized: "Networks.commands.note", defaultValue: "This network links with its commands below")
                    : String(localized: "Networks.server.note", defaultValue: "Your server reaches this network for you. There is nothing to link"))
            ) {
                EmptyView()
            }
        }
    }

    private func unlink() {
        guard let entry = list.entry(id), let api else { return }
        unlinking = true
        Task {
            defer { unlinking = false }
            do {
                try await api.gatewayUnregister(entry.account.rawValue, jid: entry.jid)
                list.setRegistered(false, for: entry)
            } catch {
                errorMessage = XMPPError.from(error).message
            }
        }
    }
}
