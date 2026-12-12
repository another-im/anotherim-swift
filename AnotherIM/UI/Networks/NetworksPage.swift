import SwiftfulRouting
import SwiftUI

/// The network's glyph, white on a disc of its colour, sized with the text.
struct GatewayMark: View {
    let network: ChatNetwork
    var side: CGFloat = SharedStyle.Size.tile

    var body: some View {
        let scaled = SharedStyle.Fonts.element(side)
        Image(systemName: network.symbol)
            .font(.system(size: scaled * 0.45, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: scaled, height: scaled)
            .background(network.color, in: Circle())
            .accessibilityHidden(true)
    }
}

/// A gateway's mark, name and address at the top of its pages.
struct GatewayHeader: View {
    let entry: GatewayEntry

    var body: some View {
        VStack(spacing: SharedStyle.Space.x8) {
            GatewayMark(network: entry.network, side: 64)
            Text(entry.title)
                .font(SharedStyle.Fonts.title3.weight(.semibold))
                .foregroundStyle(SharedStyle.Colors.Text.main)
            Text(entry.jid)
                .font(SharedStyle.Fonts.subheadline)
                .foregroundStyle(SharedStyle.Colors.Text.sub)
                .textSelection(.enabled)
        }
        .frame(maxWidth: .infinity)
        .multilineTextAlignment(.center)
        .listRowBackground(Color.clear)
    }
}

extension GatewayEntry {
    /// how the account stands with it, in a word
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

/// An account's networks: the gateways to other networks its server lists, each with how the account stands
/// with it.
struct NetworksPage: View {
    @Environment(\.router) private var router
    @EnvironmentObject private var env: AppEnvironment
    @ObservedObject private var list = GatewayList.shared

    let account: BareJID

    var body: some View {
        KitList {
            Section {
                let gateways = list.gateways(of: account)
                if !list.isLoaded(account) {
                    if list.failed.contains(account) {
                        note(String(localized: "Networks.unreachable", defaultValue: "Couldn’t ask your server"))
                    } else {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                    }
                } else if gateways.isEmpty {
                    note(String(localized: "Networks.none", defaultValue: "Your server has no gateways to other networks"))
                } else {
                    ForEach(gateways) { row($0) }
                }
            }
        }
        .listStyle(.insetGrouped)
        .kitBar(
            String(localized: "Networks.title", defaultValue: "Networks"),
            subtitle: account.rawValue,
            leading: { KitBackButton { router.dismissScreen() } }
        )
        .task { await load() }
        .refreshable { await load() }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(SharedStyle.Fonts.body)
            .foregroundStyle(SharedStyle.Colors.Text.sub)
    }

    private func row(_ gateway: GatewayEntry) -> some View {
        KitNavigationRow {
            router.showScreen(.push) { _ in
                GatewayPage(id: gateway.id)
                    .environmentObject(env)
            }
        } label: {
            KitRow(
                title: gateway.title,
                showsChevron: true,
                leading: { GatewayMark(network: gateway.network) },
                trailing: {
                    Text(gateway.statusWord)
                        .font(SharedStyle.Fonts.body)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                        .lineLimit(1)
                        .fixedSize()
                }
            )
        }
        .accessibilityIdentifier("networks.\(gateway.jid)")
    }

    private func load() async {
        guard let api = try? env.api() else { return }
        await list.load(account, api: api)
    }
}

/// One gateway: how the account stands with it, Link… or Unlink… behind a question, and its commands.
struct GatewayPage: View {
    @Environment(\.router) private var router
    @EnvironmentObject private var env: AppEnvironment
    @ObservedObject private var list = GatewayList.shared

    let id: String

    @State private var asksUnlink = false
    @State private var isUnlinking = false
    @State private var commands: [TackyAPI.AdhocCommand] = []
    @State private var linking: GatewayEntry?
    @State private var running: GatewayRun?

    var body: some View {
        KitList {
            if let entry = list.entry(id) {
                Section { GatewayHeader(entry: entry) }
                linkSection(entry)
                if !commands.isEmpty {
                    commandsSection(entry)
                }
            }
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(.compact)
        .kitBar(title, leading: { KitBackButton { router.dismissScreen() } })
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
        .sheet(item: $linking) { entry in
            GatewayLinkSheet(entry: entry, api: api)
        }
        .sheet(item: $running) { run in
            GatewayCommandSheet(command: run.command, account: run.account, api: api)
        }
        .confirmationDialog(unlinkQuestion, isPresented: $asksUnlink, titleVisibility: .visible) {
            Button(String(localized: "Networks.unlink", defaultValue: "Unlink"), role: .destructive, action: unlink)
            Button(String(localized: .globalCancel), role: .cancel) {}
        } message: {
            Text(String(localized: "Networks.unlink.message", defaultValue: "Its contacts leave your contact list. Chats stay"))
        }
    }

    private var title: String {
        list.entry(id)?.title ?? ""
    }

    private var unlinkQuestion: String {
        let name = title
        return String(localized: "Networks.unlink.question", defaultValue: "Unlink \(name)?")
    }

    private var api: TackyAPI? {
        try? env.api()
    }

    @ViewBuilder
    private func linkSection(_ entry: GatewayEntry) -> some View {
        if entry.registers {
            Section {
                KitRow(
                    title: String(localized: "Networks.status", defaultValue: "Status"),
                    leading: { EmptyView() },
                    trailing: {
                        if entry.registered == nil {
                            ProgressView()
                        } else {
                            Text(entry.statusWord)
                                .font(SharedStyle.Fonts.body)
                                .foregroundStyle(SharedStyle.Colors.Text.sub)
                        }
                    }
                )
                if entry.isLinked {
                    KitNavigationRow {
                        asksUnlink = true
                    } label: {
                        KitRow(String(localized: "Networks.unlink.action", defaultValue: "Unlink…"), titleColor: SharedStyle.Colors.Status.red)
                    }
                    .disabled(isUnlinking)
                } else {
                    KitNavigationRow {
                        linking = entry
                    } label: {
                        KitRow(String(localized: "Networks.link.action", defaultValue: "Link…"), titleColor: SharedStyle.Colors.Elements.active)
                    }
                    .disabled(entry.registered == nil)
                }
            }
        } else {
            Section {
                Text(entry.commands
                    ? String(localized: "Networks.commands.note", defaultValue: "This network links with its commands below")
                    : String(localized: "Networks.server.note", defaultValue: "Your server reaches this network for you. There is nothing to link"))
                    .font(SharedStyle.Fonts.sectionNote)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                    .listRowBackground(Color.clear)
            }
        }
    }

    /// what the gateway lets the account do by its commands: how one without registration links, and its settings
    private func commandsSection(_ entry: GatewayEntry) -> some View {
        KitSection(title: String(localized: "Networks.commands", defaultValue: "Commands")) {
            ForEach(commands, id: \.node) { command in
                KitNavigationRow {
                    running = GatewayRun(command: command, account: entry.account)
                } label: {
                    KitRow(command.name.isEmpty ? command.node : command.name, showsChevron: true)
                }
            }
        }
    }

    private func unlink() {
        guard let entry = list.entry(id), let api else { return }
        isUnlinking = true
        Task {
            defer { isUnlinking = false }
            do {
                try await api.gatewayUnregister(entry.account.rawValue, jid: entry.jid)
                list.setRegistered(false, for: entry)
            } catch {
                router.showStatusToast(.warning(title: XMPPError.from(error).message))
            }
        }
    }
}

/// a command opened in its sheet
struct GatewayRun: Identifiable {
    let command: TackyAPI.AdhocCommand
    let account: BareJID

    var id: String { command.node }
}
