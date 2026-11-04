#if DEBUG
import AnotherComponents
import AnotherDesign
import AnotherFormat
import AnotherModels
import AnotherModelsFixtures
import LockCore
import LockUI
import OnboardingUI
import SwiftUI

/// The app over the fixtures, for the UI tests: `-UITestFixtures [shell|welcome|lock|setup]`
/// opens that screen with no store, network or push; `-UITestCall <state>`
/// (`Fixtures.callsState`) starts the shell in a call, `-UITestPrompt
/// certificate|captcha` with that question asked. Debug builds only.
struct FixtureRoot: View {
    let screen: String
    @AppStorage(Appearance.key) private var appearance: Appearance = .system
    @AppStorage(AccentChoice.storageKey) private var accent = AccentChoice.indigo
    /// The lock screen took the PIN: the shell follows.
    @State private var unlocked = false
    @State private var clients = ShellClients.fixtures(call: FixtureRoot.argument("-UITestCall"), prompt: FixtureRoot.argument("-UITestPrompt"))

    /// The screen the launch arguments ask for, or nil for the live app.
    static var screen: String? {
        guard ProcessInfo.processInfo.arguments.contains("-UITestFixtures") else { return nil }
        return argument("-UITestFixtures") ?? "shell"
    }

    /// The word after `name` in the launch arguments.
    private static func argument(_ name: String) -> String? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: name), arguments.indices.contains(index + 1) else { return nil }
        return arguments[index + 1]
    }

    var body: some View {
        Group {
            switch screen {
            case "welcome": WelcomeView(client: .fixture())
            case "lock" where !unlocked: LockScreen(model: LockModel(mode: .unlock, client: unlocking))
            case "setup": LockScreen(model: LockModel(mode: .setUp, client: .fixture()))
            default: AppShell(clients: clients)
            }
        }
        .tint(accent.color)
        #if os(iOS)
        .toggleStyle(.systemSwitch)
        #endif
        .preferredColorScheme(appearance.colorScheme)
    }

    /// `Fixtures.pin` opens the shell.
    private var unlocking: LockClient {
        var client = LockClient.fixture(needsPin: true)
        let unlock = client.unlock
        client.unlock = { pin, onSplitting in
            let outcome = await unlock(pin, onSplitting)
            if outcome == .opened { unlocked = true }
            return outcome
        }
        return client
    }
}

extension ShellClients {
    @MainActor
    static func fixtures(call: String? = nil, prompt: String? = nil) -> ShellClients {
        let calls = CallsClient.fixture(Fixtures.callsState(call))
        var security = SecurityClient.fixture(question: prompt == "certificate" ? Fixtures.certificateQuestion : nil)
        if prompt == "captcha" {
            security.captchas = { AsyncStream { $0.yield(Fixtures.captchaQuestion) } }
        }
        // A room's chat is the room's (its members, its topic); any other is Alice's, which takes a time to send at.
        var conversation = ConversationClient.fixture()
        conversation.header = { chat in
            guard let row = Fixtures.chats.first(where: { $0.id == chat }), row.isRoom else {
                var header = Fixtures.aliceHeader
                header.canSchedule = true
                return header
            }
            var header = ChatHeader(title: row.title, isRoom: true, status: .members(Fixtures.occupants.count), encrypted: true, members: Fixtures.occupants)
            header.subject = "Saturday: the ridge, 9:00 at the station"
            return header
        }
        return ShellClients(
            settings: .fixture(), accounts: .withPages(), onboarding: .fixture(), chatList: .withTags(),
            conversation: conversation, compose: .fixture(), details: .fixture(), media: .fixture(),
            security: security, lock: .fixture(), calls: calls, callVideo: { _ in AnyView(Color.black) },
            contacts: .fixture(), avatars: .none, call: calls.start
        )
    }
}

extension AccountsClient {
    /// The fixture's accounts with something on each page: the connection's
    /// facts, a sign-in link, two sessions, a gateway asking for a phone number, the console's lines.
    @MainActor
    static func withPages() -> AccountsClient {
        var client = AccountsClient.fixture()
        // The fixture's one stream reaches one listener; the list and the open account each want it.
        let ticks = FixtureTicks()
        let changes = client.changes()
        Task { for await _ in changes { ticks.tick() } }
        client.changes = { ticks.stream() }
        let server = client.server
        client.server = { jid in
            var info = try await server(jid)
            info.connection = [.init("transport", "TCP"), .init("tls", "1.3 · TLS_AES_128_GCM_SHA256"), .init("sm", "on")]
            return info
        }
        client.linkDevice = { jid in "xmpp:\(jid)?login;code=4f2a9c" }
        client.sessions = { _ in
            [
                AccountSession(id: "s1", name: "another.im on iPhone", connected: true),
                AccountSession(id: "s2", name: "Gajim on Linux", connected: false, lastSeen: Fixtures.now, address: "192.0.2.7")
            ]
        }
        client.gateways = { _ in [Gateway(jid: "telegram.example.org", name: "Telegram", network: "telegram", linked: false)] }
        client.gatewayStep = { _, _ in
            GatewayStep(linked: false, instructions: "Your phone number, with its country code.", form: AnotherFormat.DataForm(fields: [
                FormField(variable: "phone", kind: .text, label: "Phone", required: true)
            ]))
        }
        client.console = { _ in
            AsyncStream { lines in
                lines.yield(ConsoleLine(outgoing: true, date: Fixtures.now, xml: "<presence/>"))
                lines.yield(ConsoleLine(outgoing: false, date: Fixtures.now, xml: "<presence from='me@example.org/phone'/>"))
            }
        }
        return client
    }
}

extension ChatListClient {
    /// The fixture's chats with tags kept in memory.
    @MainActor
    static func withTags() -> ChatListClient {
        var client = ChatListClient.fixture()
        let store = FixtureTags()
        client.tags = { store.tags }
        client.tagChanges = { store.ticks.stream() }
        client.saveTag = { tag in
            var tag = tag
            if tag.id.isEmpty { tag.id = "tag-\(store.tags.count + 1)" }
            if let index = store.tags.firstIndex(where: { $0.id == tag.id }) { store.tags[index] = tag } else { store.tags.append(tag) }
            store.ticks.tick()
        }
        client.removeTag = { id in
            store.tags.removeAll { $0.id == id }
            store.ticks.tick()
        }
        return client
    }
}

/// Ticks told to every listener.
private final class FixtureTicks: @unchecked Sendable {
    private var listeners: [AsyncStream<Void>.Continuation] = []

    func stream() -> AsyncStream<Void> {
        AsyncStream { listeners.append($0) }
    }

    func tick() {
        listeners.forEach { $0.yield() }
    }
}

@MainActor
private final class FixtureTags {
    var tags: [ChatTag] = []
    let ticks = FixtureTicks()
}
#endif
