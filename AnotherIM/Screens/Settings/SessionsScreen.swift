import SwiftfulRouting
import SwiftUI

/// Reads one account's sessions (`OwnSessions`) and ends another device's
/// access (`clients revoke`), for `SessionsScreen`: anotherim-js's
/// `readSessions` and `readThisDevice`.
@MainActor
final class SessionsModel: ObservableObject {
    enum Phase: Equatable {
        /// The account is not connected: nothing can be asked.
        case offline
        case loading
        case loaded(OwnSessionList)
    }

    @Published private(set) var phase = Phase.loading
    @Published var errorMessage: String?

    let account: BareJID
    private let runtime: XMPPRuntime?
    private var generation = 0

    init(runtime: XMPPRuntime?, account: BareJID) {
        self.runtime = runtime
        self.account = account
    }

    convenience init(appEnv: AppEnvironment, account: BareJID) {
        self.init(runtime: try? appEnv.xmppRuntime(), account: account)
    }

    /// Ask again: which session is this device, whether the server lists
    /// clients, and the list, else our online resources. The resources
    /// fail to nothing; a list that fails though offered falls back to them.
    func load() async {
        generation += 1
        let asked = generation
        guard let runtime, await runtime.state(for: account).permitsOnlineActions else {
            phase = .offline
            return
        }
        if case .loaded = phase {} else { phase = .loading }
        let acc = account.rawValue
        let api = runtime.api
        async let bound = try? api.connBoundJID(acc)
        async let userAgent = try? api.accountUserAgentID(acc)
        async let supported = try? api.clientsSupported(acc)
        async let presences = try? api.presenceResources(acc, jid: acc)
        let me = ThisDevice(boundJID: await bound ?? "", userAgentID: await userAgent ?? "")
        let resources = (await presences ?? [:])
            .filter { $0.value.isOnline }
            .map { OwnResource(resource: $0.key, presence: $0.value) }
        var clients: [TackyTypes.Client]?
        if await supported == true {
            clients = try? await api.clientsList(acc)
        }
        guard asked == generation else { return }
        phase = .loaded(OwnSessions.build(clients: clients, resources: resources, me: me))
    }

    /// Read again each time the account comes online, for as long as the
    /// page shows: one opened while connecting would otherwise say
    /// "Connect to see your sessions." until pulled.
    func reloadWhenReady() async {
        guard let runtime else { return }
        let account = account
        let readies = await runtime.events { $0.account == account && $0.kind == .connectionState(.ready) }
        for await _ in readies {
            await load()
        }
    }

    /// End the session's access, then read the list again.
    func revoke(_ session: OwnSession) async {
        guard session.canRevoke, let runtime else { return }
        do {
            try await runtime.api.clientsRevoke(account.rawValue, id: session.clientID)
        } catch {
            errorMessage = XMPPError.from(error).message
        }
        await load()
    }
}

/// The account's sessions (XEP-0494; anotherim-js views/own-sessions.ts,
/// which My profile carries as a card): online now and signed in but not
/// connected, each with its software and device, its operating system or
/// device form, the address it connects from where the server says, and
/// since when it is connected or when it was last seen; this device first
/// and marked. Another device's access is ended by a swipe or the row's
/// menu, which the web does not offer yet. Without XEP-0494 on the server,
/// the devices online now, from our presence, and a line saying so.
struct SessionsScreen: View {
    @Environment(\.router) private var router
    @EnvironmentObject private var env: AppEnvironment
    @StateObject private var model: SessionsModel
    @State private var revoking: OwnSession?

    init(appEnv: AppEnvironment, account: BareJID) {
        _model = StateObject(wrappedValue: SessionsModel(appEnv: appEnv, account: account))
    }

    var body: some View {
        Form {
            switch model.phase {
            case .offline:
                SharedSection {
                    Text(String(localized: "Sessions.offline", defaultValue: "Connect to see your sessions."))
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                }

            case .loading:
                SharedSection {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                }

            case .loaded(let list):
                sections(list)
            }
        }
        .background(SharedStyle.Colors.Background.light)
        .sharedTopBar(
            title: String(localized: "Sessions.title", defaultValue: "Sessions"),
            subtitle: nil,
            leading: {
                SharedTopBarButton(
                    image: Image(systemName: "chevron.left"),
                    action: {
                        router.dismissScreen()
                    }
                )
            }
        )
        .task(id: env.accountsRevision) {
            await model.load()
        }
        .task {
            await model.reloadWhenReady()
        }
        .refreshable {
            await model.load()
        }
        .alert(
            String(localized: "Sessions.revoke.title", defaultValue: "End this session?"),
            isPresented: Binding(get: { revoking != nil }, set: { if !$0 { revoking = nil } }),
            presenting: revoking
        ) { session in
            Button(.globalCancel, role: .cancel) {}
            Button(String(localized: "Sessions.revoke", defaultValue: "Revoke"), role: .destructive) {
                Task { await model.revoke(session) }
            }
        } message: { session in
            Text(String(
                localized: "Sessions.revoke.message",
                defaultValue: "\(session.name) is signed out of this account and has to sign in again."
            ))
        }
        .alert(
            .globalError,
            isPresented: Binding(
                get: { model.errorMessage != nil },
                set: { if !$0 { model.errorMessage = nil } }
            )
        ) {
            Button(.globalOk, role: .cancel) {}
        } message: {
            Text(model.errorMessage ?? "")
        }
    }
}

private extension SessionsScreen {
    @ViewBuilder
    func sections(_ list: OwnSessionList) -> some View {
        if !list.online.isEmpty {
            SharedSection {
                ForEach(list.online) { row($0) }
            } header: {
                Text(String(localized: "Sessions.online", defaultValue: "Online now"))
            } footer: {
                if !list.managed {
                    Text(String(
                        localized: "Sessions.unmanaged",
                        defaultValue: "Not offered by this server: these are your devices online now."
                    ))
                }
            }
        }
        if !list.signedIn.isEmpty {
            SharedSection {
                ForEach(list.signedIn) { row($0) }
            } header: {
                Text(String(localized: "Sessions.signedIn", defaultValue: "Signed in, not connected"))
            }
        }
        if list.online.isEmpty, list.signedIn.isEmpty, !list.managed {
            SharedSection {
                Text(String(localized: "Sessions.unsupported", defaultValue: "Not offered by this server"))
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
            }
        }
    }

    func row(_ session: OwnSession) -> some View {
        HStack(alignment: .center, spacing: SharedStyle.Space.x12) {
            Image(systemName: Self.glyph(session.form))
                .font(SharedStyle.Fonts.title3.weight(.semibold))
                .foregroundStyle(session.here ? SharedStyle.Colors.Elements.active : SharedStyle.Colors.Text.sub)
                .frame(width: 28)

            VStack(alignment: .leading, spacing: SharedStyle.Space.x2) {
                (Text(session.name).foregroundStyle(SharedStyle.Colors.Text.main)
                    + Text(session.device.isEmpty ? "" : " · \(session.device)").foregroundStyle(SharedStyle.Colors.Text.sub))
                    .font(SharedStyle.Fonts.callout)
                Text(Self.status(session, now: .now))
                    .font(SharedStyle.Fonts.subheadline)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                let details = Self.details(session)
                if !details.isEmpty {
                    Text(details)
                        .font(SharedStyle.Fonts.caption)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer(minLength: 0)

            if session.here {
                Text(String(localized: "Sessions.thisDevice", defaultValue: "this device"))
                    .font(SharedStyle.Fonts.subheadline)
                    .foregroundStyle(SharedStyle.Colors.Elements.active)
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if session.canRevoke {
                Button(String(localized: "Sessions.revoke", defaultValue: "Revoke"), role: .destructive) {
                    revoking = session
                }
            }
        }
        .contextMenu {
            if session.canRevoke {
                Button(String(localized: "Sessions.revoke", defaultValue: "Revoke"), systemImage: "xmark.circle", role: .destructive) {
                    revoking = session
                }
            }
        }
    }
}

extension SessionsScreen {
    /// A glyph for the device form.
    static func glyph(_ form: String) -> String {
        switch form {
        case "phone", "handheld": "iphone"
        case "tablet": "ipad"
        case "web": "globe"
        case "pc": "desktopcomputer"
        default: "app.connected.to.app.below.fill"
        }
    }

    /// The form in words, for a session whose operating system is not known.
    static func formWord(_ form: String) -> String {
        switch form {
        case "phone", "handheld": String(localized: "Sessions.form.phone", defaultValue: "Phone")
        case "tablet": String(localized: "Sessions.form.tablet", defaultValue: "Tablet")
        case "web": String(localized: "Sessions.form.web", defaultValue: "Browser")
        case "pc": String(localized: "Sessions.form.pc", defaultValue: "Computer")
        default: ""
        }
    }

    /// Online, waiting to resume, or when it was last seen.
    static func status(_ session: OwnSession, now: Date) -> String {
        if session.connected {
            return String(localized: "Sessions.status.online", defaultValue: "Online")
        }
        if session.hibernated {
            return String(localized: "Sessions.status.waiting", defaultValue: "Waiting to reconnect")
        }
        guard let seen = session.lastSeen else {
            return String(localized: "Sessions.status.notConnected", defaultValue: "Not connected")
        }
        let date = now.timeIntervalSince(seen) < 86400
            ? seen.formatted(.relative(presentation: .named))
            : seen.formatted(date: .abbreviated, time: .shortened)
        return String(localized: "Sessions.status.lastSeen", defaultValue: "Last seen \(date)")
    }

    /// The operating system or form, the address, since when, and push.
    static func details(_ session: OwnSession) -> String {
        let platform = session.platform.isEmpty ? formWord(session.form) : session.platform
        var when = ""
        if session.connected, let since = session.since {
            let date = since.formatted(date: .abbreviated, time: .shortened)
            when = String(localized: "Sessions.connectedSince", defaultValue: "Connected since \(date)")
        } else if let first = session.firstSeen {
            let date = first.formatted(date: .abbreviated, time: .shortened)
            when = String(localized: "Sessions.signedInOn", defaultValue: "Signed in \(date)")
        }
        let pushName = String(localized: "Sessions.push", defaultValue: "Push notifications")
        let push = session.push && session.name != pushName ? pushName : ""
        return [platform, session.ip, when, push].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}
