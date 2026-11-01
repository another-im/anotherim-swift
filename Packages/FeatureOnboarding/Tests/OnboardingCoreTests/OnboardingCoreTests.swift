import AnotherFormat
import AnotherModels
import AnotherModelsFixtures
import Foundation
@testable import OnboardingCore
import Testing

struct AddressTargetTests {
    @Test func anAddressANameOrAServerAsTheWebClientReadsThem() {
        #expect(AddressTarget("alice", provider: "another.im") == .account("alice@another.im"))
        #expect(AddressTarget(" Alice@Example.ORG ", provider: "another.im") == .account("Alice@example.org"))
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

    @Test func theValuesKeepHiddenFieldsLeaveOutTheRepeatAndTheCreatedAccountSignsIn() async {
        var client = OnboardingClient.fixture()
        var sent: [String: [String]] = [:]
        client.registerSubmit = { _, values in sent = values }
        let model = RegistrationModel(client: client)
        await model.handle(.form(challenges: [], challenge: ""))
        model.answers = ["username": ["newbie"], "password": ["secret"], RegistrationModel.repeatVariable: ["secret"], "ocr": ["x7k2"]]
        await model.submit()
        #expect(sent == ["FORM_TYPE": ["jabber:iq:register"], "username": ["newbie"], "password": ["secret"], "ocr": ["x7k2"]])

        await model.handle(.success)
        #expect(model.state == .registered)
        #expect(model.created?.jid == "newbie@another.im")
        #expect(model.created?.password == "secret")
    }

    @Test func aRetryAnswersTheNewChallengeNotTheOld() async {
        var client = OnboardingClient.fixture()
        var round = 0
        var sent: [String: [String]] = [:]
        client.registerForm = { _ in
            round += 1
            return DataForm(fields: [
                FormField(variable: "challenge", kind: .hidden, values: ["c\(round)"]),
                FormField(variable: "ocr", kind: .text, label: "Enter the text you see", required: true)
            ])
        }
        client.registerSubmit = { _, values in sent = values }
        let model = RegistrationModel(client: client)
        await model.handle(.form(challenges: ["captcha"], challenge: "captcha"))
        await model.handle(.form(challenges: ["captcha"], challenge: "captcha"))
        model.answers["ocr"] = ["af552d"]
        await model.submit()
        #expect(sent["challenge"] == ["c2"])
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
