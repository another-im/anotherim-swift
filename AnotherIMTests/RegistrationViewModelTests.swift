import Foundation
import XCTest
@testable import AnotherIM

/// `RegistrationViewModel` over `FakeTransport`, as anotherim-web's
/// `state/registration.ts` behaves: `register connect` names the `domain`
/// and goes only once the model listens; a refused submit spends the form,
/// so OK fetches a fresh one with the answers put back, all but a picture's;
/// a sign-up that succeeded signs in as a login does.
@MainActor
final class RegistrationViewModelTests: XCTestCase {
    private let username = "ann"
    /// Spaces and a non-ASCII letter: what was typed goes as typed, untrimmed.
    private let password = " Zt-pw 9182 ü"

    /// A form as `register form` answers it: the questions, a hidden field,
    /// and with `picture` a CAPTCHA field carrying XEP-0221 media.
    private static func form(picture: Bool) -> JSONValue {
        var fields: [JSONValue] = [
            .object(["var": "FORM_TYPE", "type": "hidden", "value": .array(["jabber:iq:register"])]),
            .object(["var": "username", "type": "text-single", "label": "User", "required": true]),
            .object(["var": "password", "type": "text-private", "label": "Password", "required": true])
        ]
        if picture {
            fields.append(.object([
                "var": "ocr", "type": "text-single", "label": "Enter the text you see", "required": true,
                "media": .object(["cid": "sha1+abc@bob.xmpp.org", "type": "image/png"])
            ]))
        }
        return .object(["type": "form", "title": "Sign up", "fields": .array(fields)])
    }

    /// An environment whose backend answers `register form` with `form`,
    /// fires `Form` the moment `register connect` goes out (so a model that
    /// was not yet listening would miss it), and connects a new account as
    /// soon as it is enabled.
    private func environment(
        picture: Bool = false,
        challenges: [String] = [],
        challenge: String = ""
    ) async throws -> (AppEnvironment, FakeTransport) {
        let transport = FakeTransport()
        let form = Self.form(picture: picture)
        transport.onSend = { [weak transport] frame in
            guard let transport else { return }
            switch (frame.module, frame.method) {
            case ("register", "connect"), ("register", "set_challenge"):
                let chosen = frame.args["challenge"].stringValue
                transport.emit("register", "Form", [
                    "token": frame.args["token"],
                    "challenges": .array(challenges.map(JSONValue.string)),
                    "challenge": .string(chosen.isEmpty ? challenge : chosen)
                ])

            case ("register", "form"):
                if let token = frame.token { transport.answer(token, form) }

            case ("account", "exists"):
                if let token = frame.token { transport.answer(token, false) }

            case ("account", "enable"):
                transport.emit("conn", "State", ["acc": frame.args["acc"], "state": "connected"])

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

    private func waitForPhase(_ model: RegistrationViewModel, _ phase: RegistrationPhase, line: UInt = #line) async {
        await waitUntil(line: line) { await MainActor.run { model.phase == phase } }
    }

    private func fill(_ model: RegistrationViewModel) {
        model.values["username"] = [username]
        model.values["password"] = [password]
        model.confirmPassword = password
    }

    // MARK: - connect

    func testConnectNamesTheDomainAndListensBeforeItGoes() async throws {
        let (env, transport) = try await environment()
        let model = RegistrationViewModel(appEnv: env)

        model.start()
        // `Form` fired as the frame went out: only a model already listening hears it.
        await waitForPhase(model, .ready)

        let connect = try XCTUnwrap(transport.last("register", "connect"))
        XCTAssertNil(connect.token)
        XCTAssertEqual(connect.args["domain"], "another.im")
        XCTAssertEqual(connect.args["host"], .null)
        XCTAssertEqual(connect.args["token"], .string(model.token))
        XCTAssertEqual(model.visibleFields.map(\.variable), ["username", "password"])
    }

    // MARK: - a refused submit

    func testARefusedSubmitFetchesAFreshFormOnOKKeepingTheAnswers() async throws {
        let (env, transport) = try await environment()
        let model = RegistrationViewModel(appEnv: env)
        model.start()
        await waitForPhase(model, .ready)
        fill(model)

        model.submit()
        await waitUntil { transport.last("register", "submit") != nil }
        let submit = try XCTUnwrap(transport.last("register", "submit"))
        XCTAssertEqual(submit.args["values"], .object(["username": .string(username), "password": .string(password)]))

        transport.emit("register", "Error", ["token": .string(model.token), "message": "User already exists"])
        await waitForPhase(model, .error("User already exists"))

        // The challenge behind the form is spent: OK asks for a fresh one.
        model.dismissError()
        XCTAssertEqual(model.phase, .connecting)
        await waitForPhase(model, .ready)
        XCTAssertEqual(transport.calls("register", "connect").count, 2)
        XCTAssertEqual(transport.calls("register", "form").count, 2)
        XCTAssertEqual(model.value(for: "username"), username)
        XCTAssertEqual(model.value(for: "password"), password)
        XCTAssertEqual(model.confirmPassword, password)
        XCTAssertTrue(model.isInputValid)
    }

    func testAnErrorBeforeAnySubmitKeepsTheForm() async throws {
        let (env, transport) = try await environment()
        let model = RegistrationViewModel(appEnv: env)
        model.start()
        await waitForPhase(model, .ready)

        transport.emit("register", "Error", ["token": .string(model.token), "message": "Media failed"])
        await waitForPhase(model, .error("Media failed"))
        model.dismissError()

        XCTAssertEqual(model.phase, .ready)
        XCTAssertEqual(transport.calls("register", "connect").count, 1)
    }

    func testAnotherSignUpsEventsAreNotThisOnes() async throws {
        let (env, transport) = try await environment()
        let model = RegistrationViewModel(appEnv: env)
        model.start()
        await waitForPhase(model, .ready)

        transport.emit("register", "Error", ["token": "someone-else", "message": "nope"])
        await settle()
        XCTAssertEqual(model.phase, .ready)
    }

    // MARK: - a picture's answer

    func testAReconnectDropsThePicturesAnswerOnly() async throws {
        let (env, transport) = try await environment(picture: true)
        let model = RegistrationViewModel(appEnv: env)
        model.start()
        await waitForPhase(model, .ready)
        XCTAssertEqual(model.captchaVariable, "ocr")
        fill(model)
        model.values["ocr"] = ["x7k2p"]

        model.submit()
        await waitUntil { transport.last("register", "submit") != nil }
        transport.emit("register", "Error", ["token": .string(model.token), "message": "User already exists"])
        await waitForPhase(model, .error("User already exists"))
        model.dismissError()
        await waitForPhase(model, .ready)

        XCTAssertEqual(model.value(for: "username"), username)
        XCTAssertEqual(model.value(for: "password"), password)
        XCTAssertEqual(model.value(for: "ocr"), "")
        XCTAssertFalse(model.isInputValid)
    }

    // MARK: - proof of work or a picture

    func testAFormOfferingBothChallengesCanSwitchToThePicture() async throws {
        let (env, transport) = try await environment(challenges: ["pow", "captcha"], challenge: "pow")
        let model = RegistrationViewModel(appEnv: env)
        model.start()
        await waitForPhase(model, .ready)
        XCTAssertEqual(model.challenges, ["pow", "captcha"])
        XCTAssertTrue(model.canChooseChallenge)
        XCTAssertFalse(model.usesPicture)

        model.usePicture(true)
        await waitUntil { await MainActor.run { model.usesPicture } }
        let set = try XCTUnwrap(transport.last("register", "set_challenge"))
        XCTAssertEqual(set.args["challenge"], "captcha")
        XCTAssertEqual(set.args["token"], .string(model.token))

        // A fresh form after that answers the picture again.
        model.retry()
        await waitUntil { transport.calls("register", "connect").count == 2 }
        XCTAssertEqual(transport.last("register", "connect")?.args["challenge"], "captcha")
    }

    func testAFormWithOneChallengeOffersNoSwitch() async throws {
        let (env, _) = try await environment(challenges: ["pow"], challenge: "pow")
        let model = RegistrationViewModel(appEnv: env)
        model.start()
        await waitForPhase(model, .ready)
        XCTAssertFalse(model.canChooseChallenge)
    }

    // MARK: - success

    func testSuccessSignsTheNewAccountInAndEndsTheSession() async throws {
        let (env, transport) = try await environment()
        let model = RegistrationViewModel(appEnv: env)
        model.start()
        await waitForPhase(model, .ready)
        fill(model)
        model.submit()
        await waitUntil { transport.last("register", "submit") != nil }

        transport.emit("register", "Success", ["token": .string(model.token)])
        let jid = try BareJID("\(username)@another.im")
        await waitForPhase(model, .completed(jid))

        let add = try XCTUnwrap(transport.last("account", "add"))
        XCTAssertEqual(add.args["acc"], .string(jid.rawValue))
        XCTAssertEqual(add.args["password"], .string(password))
        XCTAssertNotNil(transport.last("account", "enable"))
        XCTAssertNotNil(transport.last("register", "cancel"))
        let state = await (try env.xmppRuntime()).state(for: jid)
        XCTAssertEqual(state, .ready)
    }

    func testASignUpThatCannotSignInSaysSoAndRemovesTheAccount() async throws {
        let (env, transport) = try await environment()
        let refusing = transport.onSend
        transport.onSend = { [weak transport] frame in
            guard let transport else { return }
            if frame.module == "account", frame.method == "enable" {
                transport.emit("conn", "AuthError", ["acc": frame.args["acc"], "message": "not-authorized"])
                return
            }
            refusing?(frame)
        }
        let model = RegistrationViewModel(appEnv: env)
        model.start()
        await waitForPhase(model, .ready)
        fill(model)
        model.submit()
        await waitUntil { transport.last("register", "submit") != nil }

        transport.emit("register", "Success", ["token": .string(model.token)])
        await waitUntil {
            await MainActor.run {
                if case .error = model.phase { return true }
                return false
            }
        }
        XCTAssertNotNil(transport.last("account", "remove"))
        XCTAssertNil(model.form)
        model.dismissError()
        XCTAssertEqual(model.phase, .idle)
    }
}
