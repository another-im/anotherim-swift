import Foundation
import LocalAuthentication
import XCTest
@testable import AnotherIM

/// The ways in and their order, as anotherim-js's `state/signin-methods.ts`
/// has them, and the address read against the provider.
final class SignInMethodsTests: XCTestCase {
    func testAFreshInstallOffersOAuthFirstThenTheQRCodeTheRestoreTheBrokerTheOptionsAndTheSignUp() {
        let ways = SignInMethods.methods(.init(brokerConfigured: true))
        XCTAssertEqual(ways, [.oauth, .qrCode, .restore, .sso, .options, .register])
    }

    func testTheAddAccountSheetOffersNoQRCodeAndNoRestore() {
        let ways = SignInMethods.methods(.init(brokerConfigured: true, closable: true))
        XCTAssertEqual(ways, [.oauth, .sso, .options, .register])
    }

    func testTheBrokerOnlyWhereOneIsConfigured() {
        XCTAssertEqual(SignInMethods.methods(.init(brokerConfigured: false)), [.oauth, .qrCode, .restore, .options, .register])
        XCTAssertEqual(SignInMethods.methods(.init(sso: false, brokerConfigured: true)), [.oauth, .qrCode, .restore, .options, .register])
    }

    func testABuildWithoutThePasswordWayHasNoOAuthNoOptionsAndNoSignUp() {
        XCTAssertEqual(SignInMethods.methods(.init(password: false, brokerConfigured: true)), [.qrCode, .restore, .sso])
        XCTAssertEqual(SignInMethods.methods(.init(password: false, modern: false, sso: false, backup: true)), [.restore])
    }

    func testAStoreWithAccountsIsOfferedNoRestore() {
        XCTAssertEqual(SignInMethods.methods(.init(backup: false)), [.oauth, .qrCode, .options, .register])
    }

    func testTheButtonsAfterOrLeaveTheRestoreToTheWelcome() {
        let ways = SignInMethods.methods(.init(brokerConfigured: true))
        XCTAssertEqual(SignInMethods.otherWays(ways, intro: true), [.qrCode, .sso])
        XCTAssertEqual(SignInMethods.otherWays(ways, intro: false), [.qrCode, .restore, .sso])
    }

    func testTheContexts() {
        XCTAssertTrue(SignInContext.welcome.intro)
        XCTAssertFalse(SignInContext.welcome.closable)
        XCTAssertTrue(SignInContext.addAccount.closable)
        XCTAssertFalse(SignInContext.addAccount.intro)
    }

    func testTheAddressIsReadAgainstTheProvider() throws {
        XCTAssertEqual(AddressTarget("Ann", provider: "another.im"), .account(try BareJID("ann@another.im")))
        XCTAssertEqual(AddressTarget("ann", provider: "Example.org"), .account(try BareJID("ann@example.org")))
        XCTAssertEqual(AddressTarget(" Ann@Example.org ", provider: "another.im"), .account(try BareJID("ann@example.org")))
        XCTAssertEqual(AddressTarget("example.org", provider: "another.im"), .server("example.org"))
        XCTAssertEqual(AddressTarget("", provider: "another.im"), .none)
        XCTAssertEqual(AddressTarget("ann smith", provider: "another.im"), .none)
        XCTAssertEqual(AddressTarget("ann@localhost", provider: "another.im"), .none)
        XCTAssertEqual(AddressTarget("ann", provider: "not a server"), .none)
        XCTAssertEqual(AddressTarget("ann@example.org", provider: "another.im").domain, "example.org")
    }

    func testAServerName() {
        XCTAssertTrue(SignInMethods.validServer("another.im"))
        XCTAssertTrue(SignInMethods.validServer(" xmpp.Example.org "))
        XCTAssertFalse(SignInMethods.validServer("localhost"))
        XCTAssertFalse(SignInMethods.validServer("https://example.org"))
        XCTAssertFalse(SignInMethods.validServer("example.org/path"))
        XCTAssertFalse(SignInMethods.validServer(""))
    }

    func testAnUnsupportedRefusalIsRecognised() {
        XCTAssertTrue(OAuthSignIn.unsupported("offers neither OAUTHBEARER nor X-OAUTH2"))
        XCTAssertTrue(OAuthSignIn.unsupported("the server registers no clients"))
        XCTAssertTrue(OAuthSignIn.unsupported("The page was not found"))
        XCTAssertFalse(OAuthSignIn.unsupported("timeout"))
    }
}

/// The sign-in card's model: OAuth on the provider's own page first, the
/// password where the provider has none or when asked for, the provider and
/// the connection by hand.
@MainActor
final class SignInModelTests: XCTestCase {
    private let jid = "ann@another.im"
    private let page = "https://another.im/oauth/authorization_token?state=s1"
    private let back = URL(string: "im.another.messenger:/oauth?code=c1&state=s1")!

    /// A backend whose `oauth_begin` answers the page (or `beginError`),
    /// whose `oauth_finish` adds the account, and whose accounts connect as
    /// soon as they are enabled (or are refused, `connects` false).
    private func environment(beginError: String? = nil, connects: Bool = true) async throws -> (AppEnvironment, FakeTransport) {
        let transport = FakeTransport()
        let page = page
        transport.onSend = { [weak transport] frame in
            guard let transport else { return }
            let verdict: TackyArgs = connects
                ? ["acc": frame.args["acc"], "state": "connected"]
                : ["acc": frame.args["acc"], "state": "disconnected", "error": "not-authorized"]
            switch (frame.module, frame.method) {
            case ("account", "exists"):
                if let token = frame.token { transport.answer(token, false) }

            case ("account", "oauth_begin"):
                guard let token = frame.token else { return }
                if let beginError {
                    transport.fail(token, beginError)
                } else {
                    transport.answer(token, ["url": .string(page), "state": "s1", "flow": "code", "redirect_uri": frame.args["redirect_uri"]])
                }

            case ("account", "oauth_finish"):
                if let token = frame.token { transport.answer(token, frame.args["acc"]) }
                transport.emit("conn", connects ? "State" : "AuthError", verdict)

            case ("account", "enable"):
                transport.emit("conn", connects ? "State" : "AuthError", verdict)

            case ("account", "list"):
                if let token = frame.token { transport.answer(token, .array([])) }

            default:
                if let token = frame.token { transport.answer(token, .null) }
            }
        }
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        return (env, transport)
    }

    private func model(
        _ env: AppEnvironment,
        context: SignInContext = .welcome,
        browse: @escaping @MainActor (URL) async throws -> URL?
    ) -> SignInModel {
        let live = OAuthSignIn.Host.live(env)
        return SignInModel(
            env: env,
            context: context,
            oauthHost: OAuthSignIn.Host(begin: live.begin, finish: live.finish, browse: browse),
            brokerConfigured: true
        )
    }

    // MARK: - The menu

    func testTheMenuFollowsItsContext() async throws {
        let (env, _) = try await environment()
        let welcome = model(env) { _ in nil }
        XCTAssertEqual(welcome.methods, [.oauth, .qrCode, .restore, .sso, .options, .register])
        XCTAssertEqual(welcome.otherWays, [.qrCode, .sso])
        let sheet = model(env, context: .addAccount) { _ in nil }
        XCTAssertEqual(sheet.methods, [.oauth, .sso, .options, .register])
        XCTAssertEqual(sheet.otherWays, [.sso])
        let full = SignInModel(env: env, context: .welcome, backup: false, oauthHost: .live(env), brokerConfigured: false)
        XCTAssertEqual(full.methods, [.oauth, .qrCode, .options, .register])
    }

    func testABrokerTheSettingNamesIsOffered() async throws {
        let transport = FakeTransport()
        transport.answerRequests { frame in
            frame.module == "setting" && frame.method == "get" ? .string("https://sso.example.org") : .null
        }
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        let model = SignInModel(env: env, context: .welcome, oauthHost: .live(env), brokerConfigured: false)
        XCTAssertFalse(model.methods.contains(.sso))
        await model.activate()
        XCTAssertTrue(model.methods.contains(.sso))
    }

    // MARK: - OAuth

    func testAServerAloneAsksForTheName() async throws {
        let (env, transport) = try await environment()
        let model = model(env) { _ in XCTFail("no page without a name"); return nil }
        model.address = "example.org"
        model.continueOnProvider()
        XCTAssertEqual(model.addressProblem, "Add your name to the address: name@example.org.")
        model.address = "ann/x"
        model.continueOnProvider()
        XCTAssertEqual(model.addressProblem, "That is not an address. It looks like name@another.im.")
        model.address = "ann"
        XCTAssertEqual(model.addressProblem, "", "typing clears the problem")
        await settle()
        XCTAssertNil(transport.last("account", "oauth_begin"))
    }

    func testContinueSignsInOnTheProvidersPage() async throws {
        let (env, transport) = try await environment()
        var opened: URL?
        var shownWhileOpen = false
        let back = back
        var model: SignInModel?
        model = self.model(env) { url in
            opened = url
            shownWhileOpen = model?.showsOAuth == true
            return back
        }
        let card = try XCTUnwrap(model)
        XCTAssertFalse(card.withPassword, "the provider's page is the default way in")
        card.address = "ann"
        card.continueOnProvider()
        let ann = try BareJID(jid)
        await waitUntil { await MainActor.run { card.signedIn == ann } }
        XCTAssertTrue(shownWhileOpen, "the OAuth screen is up while the page is")

        let begin = try XCTUnwrap(transport.last("account", "oauth_begin"))
        XCTAssertEqual(begin.args["acc"].stringValue, jid)
        XCTAssertEqual(begin.args["client_id"].stringValue, "anotherim")
        XCTAssertEqual(begin.args["redirect_uri"].stringValue, "im.another.messenger:/oauth")
        XCTAssertEqual(opened?.absoluteString, page)
        let finish = try XCTUnwrap(transport.last("account", "oauth_finish"))
        XCTAssertEqual(finish.args["url"].stringValue, back.absoluteString)
    }

    func testAClosedPageGoesBackToTheMenu() async throws {
        let (env, transport) = try await environment()
        let model = model(env) { _ in nil }
        model.address = jid
        await model.oauth.start(try BareJID(jid))
        XCTAssertEqual(model.oauth.stage, .idle)
        XCTAssertFalse(model.showsOAuth)
        XCTAssertNil(model.signedIn)
        XCTAssertNil(transport.last("account", "oauth_finish"))
    }

    func testAServerWithNoPageOffersThePasswordOnTheMenu() async throws {
        let (env, _) = try await environment(beginError: "example.org offers neither OAUTHBEARER nor X-OAUTH2")
        let model = model(env) { _ in XCTFail("no page to open"); return nil }
        model.address = "ann@example.org"
        await model.oauth.start(try BareJID("ann@example.org"))
        guard case .unsupported = model.oauth.stage else { return XCTFail("\(model.oauth.stage)") }
        XCTAssertFalse(model.showsOAuth, "back to the menu")
        XCTAssertFalse(model.busy)
        XCTAssertTrue(model.withPassword)
        XCTAssertEqual(model.notice, "example.org has no sign-in page of its own. Sign in with your password.")
        model.address = "ann@another.im"
        XCTAssertFalse(model.withPassword, "another server still has its page")
    }

    func testAnUnreachableServerIsAnErrorWithTryAgainAndThePassword() async throws {
        let (env, transport) = try await environment(beginError: "could not reach example.org")
        let model = model(env) { _ in nil }
        model.address = "ann@example.org"
        await model.oauth.start(try BareJID("ann@example.org"))
        XCTAssertEqual(model.oauth.stage, .error("could not reach example.org"))
        XCTAssertTrue(model.showsOAuth, "the OAuth screen says what failed")
        XCTAssertFalse(model.withPassword)
        model.retryOAuth()
        await waitUntil { transport.calls("account", "oauth_begin").count == 2 }
        await waitUntil { await MainActor.run { model.oauth.stage == .error("could not reach example.org") } }
        model.usePassword()
        XCTAssertTrue(model.withPassword)
        XCTAssertEqual(model.oauth.stage, .idle)
        XCTAssertFalse(model.showsOAuth)
    }

    func testARefusedSignInRemovesTheAccountAgain() async throws {
        let (env, transport) = try await environment(connects: false)
        let back = back
        let model = model(env) { _ in back }
        model.address = jid
        await model.oauth.start(try BareJID(jid))
        guard case .error = model.oauth.stage else { return XCTFail("\(model.oauth.stage)") }
        XCTAssertEqual(transport.last("account", "remove")?.args["acc"].stringValue, jid)
        XCTAssertNil(model.signedIn)
    }

    func testCancelLeavesTheOAuthScreen() async throws {
        let (env, _) = try await environment()
        let model = model(env) { _ in
            try await Task.sleep(for: .seconds(30))
            return nil
        }
        model.address = jid
        model.continueOnProvider()
        await waitUntil { await MainActor.run { model.oauth.stage == .browser } }
        XCTAssertTrue(model.busy)
        model.cancelOAuth()
        XCTAssertFalse(model.showsOAuth)
        XCTAssertFalse(model.busy)
    }

    // MARK: - The password

    func testThePasswordSignInGoesByTheConnectionSetByHand() async throws {
        let (env, transport) = try await environment()
        let model = model(env) { _ in XCTFail("no page"); return nil }
        model.passwordMode = true
        model.otherServer = true
        model.serverText = "Example.org"
        model.serverHost = "xmpp.example.net"
        model.serverPort = "5223"
        model.directTLS = true
        XCTAssertEqual(model.provider, "example.org")
        model.address = "ann"
        XCTAssertFalse(model.canSignIn, "no password yet")
        model.password = "pw"
        XCTAssertTrue(model.canSignIn)
        model.signInWithPassword()
        XCTAssertTrue(model.signingIn)
        let ann = try BareJID("ann@example.org")
        await waitUntil { await MainActor.run { model.signedIn == ann } }
        XCTAssertFalse(model.signingIn)
        let add = try XCTUnwrap(transport.last("account", "add"))
        XCTAssertEqual(add.args["acc"].stringValue, "ann@example.org")
        XCTAssertEqual(add.args["password"].stringValue, "pw")
        XCTAssertEqual(add.args["host"].stringValue, "xmpp.example.net")
        XCTAssertEqual(add.args["port"], 5223)
        XCTAssertEqual(add.args["tls"].stringValue, "direct")
        XCTAssertNil(transport.last("account", "oauth_begin"))
    }

    func testARefusedPasswordIsSaidOnTheMenu() async throws {
        let (env, transport) = try await environment(connects: false)
        let model = model(env) { _ in nil }
        model.passwordMode = true
        model.address = jid
        model.password = "wrong"
        model.signInWithPassword()
        await waitUntil { await MainActor.run { !model.signingIn } }
        XCTAssertFalse(model.error.isEmpty)
        XCTAssertNil(model.signedIn)
        XCTAssertEqual(transport.last("account", "remove")?.args["acc"].stringValue, jid)
        model.password = "right"
        XCTAssertEqual(model.error, "", "typing again clears it")
    }

    // MARK: - The provider

    func testTheProviderScreen() async throws {
        let (env, _) = try await environment()
        let model = model(env) { _ in nil }
        XCTAssertEqual(model.provider, "another.im")
        XCTAssertTrue(model.providerValid)
        XCTAssertEqual(model.useProviderTitle, "Use another.im")

        model.otherServer = true
        XCTAssertFalse(model.providerValid, "an empty name is not one")
        XCTAssertEqual(model.useProviderTitle, "Use this provider")
        model.serverHost = "10.0.0.1"
        XCTAssertTrue(model.nameNeeded, "a host is no server's name")
        model.serverText = "example.org"
        XCTAssertFalse(model.nameNeeded)
        XCTAssertTrue(model.providerValid)
        XCTAssertEqual(model.useProviderTitle, "Use example.org")

        model.serverPort = "70000"
        XCTAssertNotNil(model.endpointProblem)
        model.serverPort = "5222"
        model.websocketURL = "https://example.org/ws"
        XCTAssertNotNil(model.endpointProblem)
        model.websocketURL = "wss://example.org/ws"
        XCTAssertNil(model.endpointProblem)
        XCTAssertEqual(model.endpoint, AccountEndpoint(host: "10.0.0.1", port: 5222, directTLS: false, websocketURL: "wss://example.org/ws"))

        model.showsAdvanced = false
        model.openingProvider()
        XCTAssertTrue(model.showsAdvanced, "the connection by hand opens shown when any of it is set")
        model.serverHost = ""
        model.serverPort = ""
        model.websocketURL = ""
        model.openingProvider()
        XCTAssertFalse(model.showsAdvanced)
    }

    // MARK: - The sign-up

    func testTheSignUpAsksTheProviderByTheConnectionSetByHand() async throws {
        let (env, transport) = try await environment()
        let registration = RegistrationViewModel(appEnv: env)
        registration.ask("conversations.im", endpoint: AccountEndpoint())
        XCTAssertEqual(registration.selectedServer, .conversationsIM)
        await waitUntil { transport.calls("register", "connect").count == 1 }
        XCTAssertEqual(transport.last("register", "connect")?.args["domain"].stringValue, "conversations.im")

        registration.cancel()
        registration.ask("Example.org", endpoint: AccountEndpoint(host: "xmpp.example.net", port: 5223, directTLS: true))
        XCTAssertEqual(registration.selectedServer, .manual)
        XCTAssertEqual(registration.serverHost, "example.org")
        await waitUntil { transport.calls("register", "connect").count == 2 }
        let connect = try XCTUnwrap(transport.last("register", "connect"))
        XCTAssertEqual(connect.args["domain"].stringValue, "example.org")
        XCTAssertEqual(connect.args["host"].stringValue, "xmpp.example.net")
        XCTAssertEqual(connect.args["port"], 5223)
        XCTAssertEqual(connect.args["tls"].stringValue, "direct")
        registration.cancel()
    }
}

/// "Restore a backup" (web's `state/backup.ts`): inspected, the empty store
/// destroyed, imported, and given the device's keys as a fresh install has
/// them; a refused import leaves the store under the device's keys again.
@MainActor
final class RestoreBackupTests: XCTestCase {
    private var deviceKey = Data()
    private let presenceKey = Data(repeating: 0xB2, count: 32)
    private var file = URL(fileURLWithPath: NSTemporaryDirectory())

    override func setUp() async throws {
        try await super.setUp()
        AppDeviceKey.reset()
        deviceKey = try AppDeviceKey.loadOrCreate()
        file = FileManager.default.temporaryDirectory.appendingPathComponent("backup-\(UUID().uuidString).aimbak")
        try Data("not really sealed".utf8).write(to: file)
    }

    override func tearDown() async throws {
        AppDeviceKey.reset()
        try? FileManager.default.removeItem(at: file)
        try await super.tearDown()
    }

    private func presence(prompts: @escaping @MainActor () -> Void = {}) -> PresenceKeys {
        let key = presenceKey
        return PresenceKeys(
            isAvailable: { true },
            isHardwareBacked: { false },
            authenticate: { _, _, _ in prompts() },
            load: { _ in key },
            loadOrCreate: { _ in key },
            reset: {}
        )
    }

    /// A store at `status` that `destroy` makes plaintext and `import` opens
    /// (or refuses with `importError`), saying `<Destroyed>` as libtacky does.
    private func environment(importError: String? = nil, prompts: @escaping @MainActor () -> Void = {}) async throws -> (AppEnvironment, FakeTransport) {
        let transport = FakeTransport()
        let status = Locked("unlocked")
        transport.onSend = { [weak transport] frame in
            guard let transport, let token = frame.token else { return }
            switch (frame.module, frame.method) {
            case ("storage", "status"):
                transport.answer(token, .string(status.value))

            case ("storage", "inspect_backup"):
                transport.answer(token, ["created": 1, "entries": 2, "version": 1, "encrypted": true])

            case ("storage", "destroy"):
                status.value = "plaintext"
                transport.emit("storage", "Destroyed")
                transport.answer(token, "")

            case ("storage", "import"):
                if let importError {
                    transport.fail(token, importError)
                } else {
                    status.value = "unlocked"
                    transport.answer(token, ["accounts": ["ann@example.org"], "bytes": 17])
                }

            case ("storage", "encrypt"):
                status.value = "unlocked"
                transport.answer(token, "")

            case ("account", "list"):
                transport.answer(token, .array([]))

            default:
                transport.answer(token, .null)
            }
        }
        let env = AppEnvironment.makeForTesting(transport: transport, presence: presence(prompts: prompts))
        try await env.xmppRuntime().start()
        return (env, transport)
    }

    private func storageCalls(_ transport: FakeTransport) -> [String] {
        transport.sent.filter { $0.module == "storage" && $0.method != "status" && $0.method != "info" }.map(\.method)
    }

    func testARestoreDestroysTheEmptyStoreImportsAndGivesItTheDevicesKeys() async throws {
        var asked = 0
        let (env, transport) = try await environment { asked += 1 }
        let error = await env.restoreBackup(from: file, passphrase: "sealed with this")
        XCTAssertNil(error)
        XCTAssertEqual(asked, 1, "the person once, before anything is written")
        XCTAssertEqual(
            Array(storageCalls(transport).prefix(5)),
            ["inspect_backup", "destroy", "import", "set_device_key", "split"]
        )
        let imported = try XCTUnwrap(transport.last("storage", "import"))
        XCTAssertEqual(imported.args["passphrase"].stringValue, "sealed with this")
        XCTAssertTrue(imported.args["path"].stringValue.hasSuffix(".aimbak"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: imported.args["path"].stringValue), "the copy goes once read")
        XCTAssertEqual(transport.last("storage", "set_device_key")?.args["key"].stringValue, deviceKey.base64EncodedString())
        let split = try XCTUnwrap(transport.last("storage", "split"))
        XCTAssertEqual(split.args["mainKey"].stringValue, presenceKey.base64EncodedString())
        XCTAssertEqual(split.args["passphrase"].stringValue, "sealed with this")
        await settle()
        XCTAssertTrue(env.pinGatePassed, "the person passed the lock with the restore")
        XCTAssertNotEqual(env.rootState, .setupLock, "the destroy on the way is no start over")
        XCTAssertNotEqual(env.rootState, .locked)
    }

    func testARefusedImportPutsTheFreshStoreUnderTheDevicesKeysAgain() async throws {
        let (env, transport) = try await environment(importError: "wrong passphrase")
        let error = await env.restoreBackup(from: file, passphrase: "not it")
        XCTAssertEqual(error, "wrong passphrase")
        XCTAssertEqual(storageCalls(transport), ["inspect_backup", "destroy", "import", "encrypt", "split"])
        XCTAssertEqual(transport.last("storage", "encrypt")?.args["key"].stringValue, deviceKey.base64EncodedString())
        await settle()
        XCTAssertNotEqual(env.rootState, .setupLock)
    }

    func testTheRestoreScreenSaysWhatIsMissingAndWhatWasRefused() async {
        var restored: [(URL, String)] = []
        let model = SignInRestoreModel { file, passphrase in
            restored.append((file, passphrase))
            return "wrong passphrase"
        }
        XCTAssertFalse(model.ready)
        await model.restore()
        XCTAssertEqual(model.problem, "Choose the backup file first.")
        model.file = file
        XCTAssertEqual(model.problem, "", "a change clears it")
        await model.restore()
        XCTAssertEqual(model.problem, "A passphrase is needed: the one the backup was sealed with, or one to lock this device with.")
        model.passphrase = "pw"
        XCTAssertTrue(model.ready)
        await model.restore()
        XCTAssertEqual(restored.map(\.1), ["pw"])
        XCTAssertEqual(model.problem, "wrong passphrase")
        XCTAssertFalse(model.busy)
    }
}

/// A value the fake transport's handler changes from its own thread.
private final class Locked: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: String

    init(_ value: String) {
        stored = value
    }

    var value: String {
        get {
            lock.lock()
            defer { lock.unlock() }
            return stored
        }
        set {
            lock.lock()
            stored = newValue
            lock.unlock()
        }
    }
}
