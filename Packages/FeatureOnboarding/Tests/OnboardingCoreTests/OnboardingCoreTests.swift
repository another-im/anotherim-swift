import AnotherFormat
import AnotherModels
import AnotherModelsFixtures
import Foundation
@testable import OnboardingCore
import Testing

struct AddressTargetTests {
    @Test func anAddressANameOrAServerAsTheWebClientReadsThem() {
        #expect(AddressTarget("alice", provider: "another.im") == .account("alice@another.im"))
        #expect(AddressTarget(" Alice@Example.ORG ", provider: "another.im") == .account("alice@example.org"))
        #expect(AddressTarget("example.org", provider: "another.im") == .server("example.org"))
        #expect(AddressTarget("al ice", provider: "another.im") == .invalid)
        #expect(AddressTarget("a/b", provider: "another.im") == .invalid)
        #expect(AddressTarget("a@b@c", provider: "another.im") == .invalid)
        #expect(AddressTarget("a@nodot", provider: "another.im") == .invalid)
        #expect(AddressTarget("", provider: "another.im") == .invalid)
    }

    @Test func serverNames() {
        #expect(AddressTarget.isServer("another.im"))
        #expect(AddressTarget.isServer("xmpp-1.Example.org"))
        #expect(!AddressTarget.isServer("localhost"))
        #expect(!AddressTarget.isServer("-bad.org"))
        #expect(!AddressTarget.isServer("bad-.org"))
    }
}

@MainActor
struct SignInModelTests {
    @Test func theProvidersPageComesFirstAndAServerWithoutOneAsksForThePassword() async {
        let model = SignInModel(client: .fixture())
        model.address = "testman001"
        #expect(!model.showsPassword)
        #expect(model.canSignIn)
        await model.beginOAuth()
        guard case .browser = model.oauth else {
            Issue.record("another.im has its page")
            return
        }

        model.cancelOAuth()
        model.address = "bob@example.org"
        await model.beginOAuth()
        #expect(model.oauth == .idle)
        #expect(model.showsPassword, "no page there: the password instead")
        #expect(!model.canSignIn, "and it is still empty")
    }

    @Test func aRefusedPasswordSaysSoAndTakesTheAccountAway() async {
        var client = OnboardingClient.fixture()
        var removed: [String] = []
        client.remove = { removed.append($0) }
        let model = SignInModel(client: client)
        model.passwordMode = true
        model.address = "testman001"
        model.password = "wrong"
        await model.signInWithPassword()
        #expect(model.banner == .auth)
        #expect(removed == ["testman001@another.im"])
        #expect(model.signedIn == nil)
        #expect(!model.isBusy)

        model.password = Fixtures.password
        await model.signInWithPassword()
        #expect(model.signedIn == "testman001@another.im")
    }

    @Test func anAccountAlreadyOnThisDeviceIsRefusedBeforeAnythingIsSent() async {
        var client = OnboardingClient.fixture()
        var sent = 0
        var removed: [String] = []
        client.accounts = { [Account(jid: "testman001@another.im", name: "testman001", connection: .disabled)] }
        client.signIn = { _, _, _ in
            sent += 1
            return AsyncStream { $0.yield(.authFailed); $0.finish() }
        }
        client.oauthBegin = { _, _ in
            sent += 1
            throw CancellationError()
        }
        client.signInWithLink = { _ in
            sent += 1
            return "testman001@another.im"
        }
        client.remove = { removed.append($0) }
        let model = SignInModel(client: client)
        model.passwordMode = true
        model.address = "TestMan001@Another.IM"
        model.password = "wrong"
        await model.signInWithPassword()
        #expect(model.banner == .exists(enabled: false))

        model.banner = nil
        await model.beginOAuth()
        #expect(model.banner == .exists(enabled: false))
        #expect(model.oauth == .idle)

        model.banner = nil
        #expect(await model.signIn(link: "xmpp:testman001@another.im?login;token=t") == nil)
        #expect(model.banner == .exists(enabled: false))

        #expect(sent == 0)
        #expect(removed.isEmpty)
        #expect(!model.isBusy)
    }

    @Test func aFailedLinkRemovesOnlyAnAccountItAdded() async {
        var client = OnboardingClient.fixture()
        var removed: [String] = []
        let here = "old@example.org"
        client.accounts = { [Account(jid: here, name: "old")] }
        client.watch = { _ in AsyncStream { $0.yield(.authFailed); $0.finish() } }
        client.remove = { removed.append($0) }
        let model = SignInModel(client: client)

        // A link whose address cannot be read, for an account already here.
        client.signInWithLink = { _ in here }
        let unread = SignInModel(client: client)
        #expect(await unread.signIn(link: "xmpp:?login;token=t") == nil)
        #expect(unread.banner == .auth)
        #expect(removed.isEmpty, "the account was here before: it stays")

        #expect(await model.signIn(link: "xmpp:new@example.org?login;token=t") == nil)
        #expect(model.banner == .auth)
        #expect(removed == [Fixtures.account], "the fixture's link adds this one")
    }

    @Test func eachFailureHasItsOwnBanner() async {
        for (verdict, banner) in [(SignInProgress.authFailed, SignInModel.Banner.auth), (.connectionFailed, .connection), (.notResponding, .notResponding)] {
            var client = OnboardingClient.fixture()
            client.signIn = { _, _, _ in AsyncStream { $0.yield(verdict); $0.finish() } }
            client.remove = { _ in }
            let model = SignInModel(client: client)
            model.passwordMode = true
            model.address = "testman001"
            model.password = "any"
            await model.signInWithPassword()
            #expect(model.banner == banner, "#13: \(verdict)")
        }
    }

    @Test func aSignInWithNoVerdictInTimeFails() async {
        var client = OnboardingClient.fixture()
        var removed: [String] = []
        let silent = AsyncStream.makeStream(of: SignInProgress.self)
        client.signIn = { _, _, _ in silent.stream }
        client.remove = { removed.append($0) }
        let model = SignInModel(client: client)
        model.timeout = .milliseconds(100)
        model.passwordMode = true
        model.address = "testman001"
        model.password = "any"
        silent.continuation.yield(.state("waiting"))
        await model.signInWithPassword()
        #expect(model.banner == .notResponding, "#13: no verdict in time is not \"not reached\"")
        #expect(removed == ["testman001@another.im"])
        #expect(!model.isBusy)
        #expect(model.liveState == nil)
    }

    @Test func theAccountALoginLinkNames() {
        #expect(SignInModel.account(inLink: "xmpp:Me@Example.org?login;token=t") == "me@example.org")
        #expect(SignInModel.account(inLink: "xmpp://auth@host/me%40example.org?login") == "me@example.org")
        #expect(SignInModel.account(inLink: "xmpp://auth@host/me@example.org/res?login") == "me@example.org")
        #expect(SignInModel.account(inLink: "xmpp:?login") == nil)
        #expect(SignInModel.account(inLink: "https://example.org") == nil)
    }

    @Test func addressProblems() {
        let model = SignInModel(client: .fixture())
        model.address = "example.org"
        #expect(model.addressProblem == .needsName(server: "example.org"))
        model.address = "a b"
        #expect(model.addressProblem == .notAnAddress(server: "another.im"))
        model.address = ""
        #expect(model.addressProblem == nil)
    }

    @Test func onlyALoginLinkSignsIn() async {
        let model = SignInModel(client: .fixture())
        #expect(await model.signIn(link: "https://example.org") == "That is not a sign-in code or an invitation link.")
        #expect(await model.signIn(link: "xmpp:me@example.org?login;token=t;ua=u;mech=m") == nil)
        #expect(model.signedIn == Fixtures.account)
    }
}

@MainActor
struct WelcomeModelTests {
    private struct Refusal: Error {}

    @Test func theTurnedOffAccountsAreListedAndTurnedOn() async {
        var client = OnboardingClient.fixture()
        var enabled: [String] = []
        client.accounts = {
            [Account(jid: "a@example.org", name: "a", connection: .disabled), Account(jid: "b@example.org", name: "b", connection: .offline)]
        }
        client.enable = { jid in
            guard jid == "a@example.org" else { throw Refusal() }
            enabled.append(jid)
        }
        let model = WelcomeModel(client: client)
        await model.load()
        #expect(model.disabled.map(\.jid) == ["a@example.org"])

        await model.turnOn("b@example.org")
        #expect(model.problem != nil)
        await model.turnOn("a@example.org")
        #expect(enabled == ["a@example.org"])
        #expect(model.disabled.isEmpty)
        #expect(model.problem == nil)
        #expect(model.enabling == nil)
    }
}

@MainActor
struct RegistrationModelTests {
    private func ready() async -> RegistrationModel {
        let model = RegistrationModel(client: .fixture())
        await model.handle(.form(challenges: ["captcha", "pow"], challenge: "captcha"))
        return model
    }

    @Test func theFormHidesHiddenFieldsAndAsksThePasswordTwice() async {
        let model = await ready()
        #expect(model.state == .ready)
        #expect(model.fields.map(\.variable) == ["username", "password", RegistrationModel.repeatVariable, "ocr"])
        #expect(model.offersBoth)
        #expect(!model.usesProofOfWork)
    }

    @Test func requiredFieldsAndTheRepeatAreChecked() async {
        let model = await ready()
        model.answers["username"] = ["newbie"]
        await model.submit()
        #expect(model.problem == .missing(["Password", "Repeat password", "Enter the text you see"]))

        model.answers["password"] = ["secret"]
        model.answers[RegistrationModel.repeatVariable] = ["secreT"]
        model.answers["ocr"] = ["  "]
        await model.submit()
        #expect(model.problem == .missing(["Enter the text you see"]), "a blank answer is no answer")

        model.answers["ocr"] = ["x7k2"]
        await model.submit()
        #expect(model.problem == .mismatch)
    }

    @Test func theValuesLeaveOutHiddenFieldsAndTheRepeatAndTheCreatedAccountSignsIn() async {
        var client = OnboardingClient.fixture()
        var sent: [String: [String]] = [:]
        client.registerSubmit = { _, values in sent = values }
        let model = RegistrationModel(client: client)
        await model.handle(.form(challenges: [], challenge: ""))
        model.answers = ["username": ["newbie"], "password": ["secret"], RegistrationModel.repeatVariable: ["secret"], "ocr": ["x7k2"]]
        await model.submit()
        #expect(sent == ["username": ["newbie"], "password": ["secret"], "ocr": ["x7k2"]])

        await model.handle(.success)
        #expect(model.state == .registered)
        #expect(model.created?.jid == "newbie@another.im")
        #expect(model.created?.password == "secret")
    }

    /// libtacky solves the proof of work only when `SHA-256` is not among
    /// the values, and keeps the form's own `challenge` and `sid`.
    @Test func noHiddenFieldIsSentSoLibtackySolvesTheProofOfWork() async {
        var client = OnboardingClient.fixture()
        var sent: [String: [String]] = [:]
        client.registerForm = { _ in
            DataForm(fields: [
                FormField(variable: "FORM_TYPE", kind: .hidden, values: ["jabber:iq:register"]),
                FormField(variable: "challenge", kind: .hidden, values: ["c1"]),
                FormField(variable: "SHA-256", kind: .hidden),
                FormField(variable: "username", kind: .text, label: "User", required: true)
            ])
        }
        client.registerSubmit = { _, values in sent = values }
        let model = RegistrationModel(client: client)
        await model.handle(.form(challenges: ["pow"], challenge: "pow"))
        model.answers["username"] = ["newbie"]
        await model.submit()
        #expect(sent == ["username": ["newbie"]])
    }

    @Test func aNewPictureClearsTheOldAnswer() async {
        let model = await ready()
        model.answers["ocr"] = ["244479"]
        await model.handle(.media(variable: "ocr"))
        #expect(model.answers["ocr"] == nil)
        #expect(model.fields.first { $0.variable == "ocr" }?.media != nil)
    }

    @Test func typedAnswersWinOverThePrefillOnARetry() async {
        var client = OnboardingClient.fixture()
        let fixture = client.registerForm
        client.registerForm = { token in
            var form = try await fixture(token)
            form.fields[1].values = ["suggested"]
            return form
        }
        let model = RegistrationModel(client: client)
        model.answers["username"] = ["mine"]
        await model.handle(.form(challenges: [], challenge: ""))
        #expect(model.answers["username"] == ["mine"])
    }

    @Test func aServerNameThatWillNotDoFails() async {
        let model = RegistrationModel(client: .fixture())
        model.server.domain = "localhost"
        await model.ask()
        #expect(model.state == .failed("That is not a server name."))
    }
}

private struct Refusal: LocalizedError {
    let errorDescription: String?
}

/// A value the client's closures change and the test reads.
@MainActor
private final class Box<Value> {
    var value: Value
    init(_ value: Value) { self.value = value }
}

@MainActor
private func eventually(_ done: () -> Bool) async {
    for _ in 0..<1000 where !done() { await Task.yield() }
}

@MainActor
struct OAuthTests {
    @Test func aProviderFailingOtherwiseIsSaidAndThePasswordStaysHidden() async {
        var client = OnboardingClient.fixture()
        client.oauthBegin = { _, _ in throw Refusal(errorDescription: "The network connection was lost") }
        let model = SignInModel(client: client)
        model.address = "testman001"
        await model.beginOAuth()
        #expect(model.oauth == .failed("The network connection was lost"))
        #expect(!model.showsPassword)
    }

    @Test func thePageComingBackSignsInTheAccountItNames() async throws {
        let finished = Box<[String]>([])
        var client = OnboardingClient.fixture()
        client.oauthFinish = { _, _ in "TestMan001@another.im" }
        client.watch = { _ in AsyncStream { $0.yield(.state("binding")); $0.yield(.connected); $0.finish() } }
        client.finish = { finished.value.append($0) }
        let model = SignInModel(client: client)
        model.address = "testman001"
        await model.finishOAuth(try #require(URL(string: "im.another.messenger:/oauth?code=c")))
        #expect(model.oauth == .idle)
        #expect(model.signedIn == "TestMan001@another.im")
        #expect(finished.value == ["TestMan001@another.im"])
    }

    @Test func aPageThatFailsAfterItCameBackRemovesOnlyAnAccountItAdded() async throws {
        let removed = Box<[String]>([])
        var client = OnboardingClient.fixture()
        client.accounts = { [Account(jid: "old@another.im", name: "old")] }
        client.oauthFinish = { _, _ in "Old@another.im" }
        client.watch = { _ in AsyncStream { $0.yield(.authFailed); $0.finish() } }
        client.remove = { removed.value.append($0) }
        let model = SignInModel(client: client)
        model.address = "testman001"
        let url = try #require(URL(string: "im.another.messenger:/oauth?code=c"))
        await model.finishOAuth(url)
        #expect(model.banner == .auth)
        #expect(removed.value.isEmpty, "the account was here before")

        client.oauthFinish = { _, _ in throw Refusal(errorDescription: "invalid_grant") }
        let refused = SignInModel(client: client)
        refused.address = "testman001"
        await refused.finishOAuth(url)
        #expect(refused.oauth == .failed("invalid_grant"))
    }

    @Test func aPageForAnAccountAlreadyHereOrNoAddressSignsNothingIn() async throws {
        let asked = Box(0)
        var client = OnboardingClient.fixture()
        client.accounts = { [Account(jid: "testman001@another.im", name: "testman001")] }
        client.oauthFinish = { jid, _ in
            asked.value += 1
            return jid
        }
        let url = try #require(URL(string: "im.another.messenger:/oauth?code=c"))
        let model = SignInModel(client: client)
        await model.finishOAuth(url)
        #expect(model.oauth == .idle, "no address: nothing to finish")
        model.address = "testman001"
        await model.finishOAuth(url)
        #expect(model.oauth == .idle)
        #expect(model.banner == .exists(enabled: true))
        #expect(asked.value == 0)
    }
}

@MainActor
struct SignInFailureTests {
    @Test func accountsThatCannotBeReadStopTheSignInAndSaySo() async {
        let sent = Box(0)
        var client = OnboardingClient.fixture()
        client.accounts = { throw Refusal(errorDescription: "the store is locked") }
        client.signIn = { _, _, _ in
            sent.value += 1
            return AsyncStream { $0.finish() }
        }
        let model = SignInModel(client: client)
        model.passwordMode = true
        model.address = "testman001"
        model.password = "any"
        await model.signInWithPassword()
        #expect(model.banner == .other("the store is locked"))
        #expect(sent.value == 0)
    }

    @Test func aLinkTheBackendRefusesIsSaidInItsWords() async {
        var client = OnboardingClient.fixture()
        client.signInWithLink = { _ in throw Refusal(errorDescription: "the token expired") }
        let model = SignInModel(client: client)
        #expect(await model.signIn(link: "xmpp:me@example.org?login;token=t") == "Could not sign in with the code: the token expired")
        #expect(!model.isBusy)
    }

    @Test func aLinksFragmentIsNoPartOfItsAccount() {
        #expect(SignInModel.account(inLink: "xmpp:me@example.org?login;token=t#me@other.org") == "me@example.org")
        #expect(SignInModel.account(inLink: "xmpp:#me@example.org?login") == nil)
    }
}

@MainActor
struct RegistrationFlowTests {
    @Test func aServerAskedLeadsByItsEventsToTheFormAndTheAccount() async {
        let model = RegistrationModel(client: .fixture())
        await model.ask()
        await eventually { model.form?.fields.contains { $0.media != nil } == true }
        #expect(model.state == .ready)
        #expect(model.challenges == ["captcha", "pow"])
        model.answers = ["username": ["newbie"], "password": ["secret"], RegistrationModel.repeatVariable: ["secret"], "ocr": ["x7k2"]]
        await model.submit()
        await eventually { model.state == .registered }
        #expect(model.created?.jid == "newbie@another.im")
    }

    @Test func aRetryAsksAgainKeepingWhatWasTyped() async {
        let starts = Box(0)
        let events = AsyncStream.makeStream(of: RegistrationEvent.self)
        var client = OnboardingClient.fixture()
        client.registerEvents = { _ in events.stream }
        client.registerStart = { _, _ in
            starts.value += 1
            events.continuation.yield(.form(challenges: [], challenge: ""))
        }
        let model = RegistrationModel(client: client)
        await model.ask()
        await eventually { model.state == .ready }
        model.answers["username"] = ["mine"]
        await model.retry()
        #expect(model.state == .asking)
        await eventually { model.state == .ready }
        #expect(starts.value == 2)
        #expect(model.answers["username"] == ["mine"])
    }

    @Test func theChosenChallengeIsToldToTheServer() async {
        let told = Box<[String]>([])
        var client = OnboardingClient.fixture()
        client.registerChallenge = { _, which in told.value.append(which) }
        let model = RegistrationModel(client: client)
        await model.setChallenge("pow")
        #expect(model.usesProofOfWork)
        #expect(told.value == ["pow"])
    }

    @Test func aCancelledRegistrationHearsNoMore() async {
        let cancelled = Box(0)
        let events = AsyncStream.makeStream(of: RegistrationEvent.self)
        var client = OnboardingClient.fixture()
        client.registerEvents = { _ in events.stream }
        client.registerStart = { _, _ in }
        client.registerCancel = { _ in cancelled.value += 1 }
        let model = RegistrationModel(client: client)
        await model.ask()
        // The listener waits on the events by now.
        for _ in 0..<100 { await Task.yield() }
        await model.cancel()
        #expect(cancelled.value == 1)
        events.continuation.yield(.failure("too late"))
        for _ in 0..<100 { await Task.yield() }
        #expect(model.state == .asking)
    }

    @Test func anEventAlreadyInTheStreamIsNotHandledAfterACancel() async {
        let asked = Box(0)
        let events = AsyncStream.makeStream(of: RegistrationEvent.self)
        var client = OnboardingClient.fixture()
        client.registerEvents = { _ in events.stream }
        client.registerStart = { _, _ in events.continuation.yield(.form(challenges: [], challenge: "")) }
        client.registerCancel = { _ in }
        client.registerForm = { _ in
            asked.value += 1
            return DataForm(fields: [])
        }
        let model = RegistrationModel(client: client)
        await model.ask()
        await model.cancel()
        for _ in 0..<100 { await Task.yield() }
        #expect(asked.value == 0)
        #expect(model.state == .asking)
    }

    @Test func theServersPrefillAnswersAFieldNobodyTyped() async {
        var client = OnboardingClient.fixture()
        client.registerForm = { _ in
            DataForm(fields: [
                FormField(variable: "FORM_TYPE", kind: .hidden, values: ["jabber:iq:register"]),
                FormField(variable: "username", kind: .text, label: "Username", values: ["suggested"])
            ])
        }
        let model = RegistrationModel(client: client)
        await model.handle(.form(challenges: [], challenge: ""))
        #expect(model.answers == ["username": ["suggested"]], "a hidden field is not an answer")
    }

    @Test func aFormThatCannotBeFetchedFails() async {
        var client = OnboardingClient.fixture()
        client.registerForm = { _ in throw Refusal(errorDescription: "service unavailable") }
        let model = RegistrationModel(client: client)
        await model.handle(.form(challenges: [], challenge: ""))
        #expect(model.state == .failed("service unavailable"))
        await model.handle(.failure("conflict"))
        #expect(model.state == .failed("conflict"))
    }

    @Test func anAccountMadeWithoutAUsernameCannotSignIn() async {
        let model = RegistrationModel(client: .fixture())
        await model.handle(.success)
        #expect(model.state == .registered)
        #expect(model.problem == .noUsername)
        #expect(model.created == nil)
    }
}
